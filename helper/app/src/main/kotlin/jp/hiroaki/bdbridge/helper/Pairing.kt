package jp.hiroaki.bdbridge.helper

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Locale

/**
 * A phone that was let in with a code shown on the TV. Only a hash of its token is kept. Its last use is written
 * by a request's thread and read by the screen's, which holds the device and not the lock it was written under.
 */
class Device(
    val id: String, val label: String, val tokenHash: String, val createdAt: Long, @Volatile var lastUsedAt: Long?,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("id", id).put("label", label).put("createdAt", createdAt).put("lastUsedAt", lastUsedAt ?: JSONObject.NULL)
}

/** What redeeming a code came to. */
sealed class Pairing {
    class Granted(val token: String, val device: Device) : Pairing()
    object NoCode : Pairing()
    object BadCode : Pairing()
    object Locked : Pairing()
    /**
     * The right code, and the file of the registered devices did not take the registration: nothing is registered, and
     * the code still holds.
     */
    object NotKept : Pairing()
}

/** What revoking a device came to. */
enum class Revocation {
    Done,
    /** No device of the id is registered. */
    NoSuchDevice,
    /** The file of the registered devices did not take the revoke: the device is still registered, its token good. */
    NotKept,
}

/**
 * Registration by a 6-digit code: the TV screen shows one for five minutes; a phone posts it once and
 * gets a token. Five wrong codes end the code and lock registration for ten minutes. Tokens are random,
 * stored hashed, and revoked per device on the TV screen. Nothing else lets a client in. A registration or a revoke
 * is made once the file has taken it. What goes wrong is told to `warn`, which on the television writes it to the log.
 */
class Devices(private val file: File, private val warn: (String) -> Unit) {
    private val random = SecureRandom()
    private val devices = ArrayList<Device>()
    private var code: String? = null
    private var codeExpiresAt = 0L
    private var failures = 0
    private var lockedUntil = 0L
    private var registered: Device? = null

    init { load() }

    @Synchronized fun list(): List<Device> = devices.map { it }

    @Synchronized fun showCode(now: Long = System.currentTimeMillis()): String? {
        if (now < lockedUntil) return null
        if (code == null || now >= codeExpiresAt) {
            // ASCII digits whatever the television's language: they are what a phone types and what is compared.
            code = String.format(Locale.ROOT, "%06d", random.nextInt(1_000_000))
            codeExpiresAt = now + CODE_LIFETIME_MS
        }
        return code
    }

    @Synchronized fun hideCode() { code = null }

    @Synchronized fun redeem(given: String, label: String, now: Long = System.currentTimeMillis()): Pairing {
        if (now < lockedUntil) return Pairing.Locked
        val current = code
        if (current == null || now >= codeExpiresAt) { code = null; return Pairing.NoCode }
        if (!MessageDigest.isEqual(current.toByteArray(), given.toByteArray())) {
            failures++
            if (failures >= MAX_FAILURES) {
                failures = 0
                code = null
                lockedUntil = now + LOCK_MS
                return Pairing.Locked
            }
            return Pairing.BadCode
        }
        val bytes = ByteArray(32).also { random.nextBytes(it) }
        val token = Base64.encodeUrlSafe(bytes)
        val device = Device(newId(), label.take(64).ifBlank { "端末" }, hash(token), now, null)
        // The file first: a registration it does not take is not made, and leaves the code, its time and the count of
        // wrong codes as they were, so that the same code is taken once the file can be written.
        if (!save(devices + device, "register")) return Pairing.NotKept
        code = null
        failures = 0
        devices.add(device)
        registered = device
        return Pairing.Granted(token, device)
    }

    /** The phone let in since the screen last asked, so the screen can stop showing a code. */
    @Synchronized fun takeRegistered(): Device? = registered.also { registered = null }

    @Synchronized fun authenticate(token: String, now: Long = System.currentTimeMillis()): Device? {
        val h = hash(token)
        val device = devices.firstOrNull { MessageDigest.isEqual(it.tokenHash.toByteArray(), h.toByteArray()) } ?: return null
        if (device.lastUsedAt == null || now - device.lastUsedAt!! > 60_000) {
            // Kept in memory whether the file takes it or not, so that a file that cannot be written is tried again a
            // minute later rather than at every request; the request is answered either way.
            device.lastUsedAt = now
            save(devices, "last use")
        }
        return device
    }

    @Synchronized fun revoke(id: String): Revocation {
        val left = devices.filter { it.id != id }
        if (left.size == devices.size) return Revocation.NoSuchDevice
        // The file first, as for a registration: a revoke it does not take leaves the device registered.
        if (!save(left, "revoke")) return Revocation.NotKept
        devices.removeAll { it.id == id }
        return Revocation.Done
    }

    private fun newId(): String {
        val bytes = ByteArray(8).also { random.nextBytes(it) }
        return bytes.joinToString("") { "%02x".format(it) }
    }

    private fun hash(token: String): String =
        MessageDigest.getInstance("SHA-256").digest(token.toByteArray()).joinToString("") { "%02x".format(it) }

    private fun load() {
        if (!file.exists()) return
        try {
            val arr = JSONObject(file.readText()).optJSONArray("devices") ?: JSONArray()
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                devices.add(Device(o.getString("id"), o.getString("label"), o.getString("tokenHash"), o.getLong("createdAt"),
                    if (o.isNull("lastUsedAt")) null else o.getLong("lastUsedAt")))
            }
        } catch (e: Exception) {
            // A file that cannot be read registers nobody, and the next registration or revoke writes over it.
            devices.clear()
            warn("read ${file.name}: $e")
        }
    }

    /**
     * Writes `list` as the file, and says whether it is now the file: false where its bytes could not be written or
     * not renamed into place (writeWhole), the file left as it was and what stopped it warned of, after `what`. A
     * registration or a revoke is written before it is made, and is not made where the file did not take it; a
     * device's last use is kept in memory all the same, until a later write takes it with the rest.
     */
    private fun save(list: List<Device>, what: String): Boolean {
        val arr = JSONArray()
        for (d in list) arr.put(d.toJson().put("tokenHash", d.tokenHash))
        val written = try {
            writeWhole(file, JSONObject().put("devices", arr).toString().toByteArray())
        } catch (e: IOException) {
            warn("$what: $e")
            return false
        }
        if (!written) warn("$what: rename ${file.name}.tmp")
        return written
    }

    companion object {
        const val CODE_LIFETIME_MS = 5 * 60 * 1000L
        const val LOCK_MS = 10 * 60 * 1000L
        const val MAX_FAILURES = 5
    }
}
