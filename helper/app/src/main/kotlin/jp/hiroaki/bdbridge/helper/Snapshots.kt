package jp.hiroaki.bdbridge.helper

import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream

/**
 * What the helper knows of one broadcasting type's copy. `guideHash` hashes the bytes of its guide, which is how a
 * copy made again tells whether the guide changed, and so whether `changedAt` moves.
 */
class TypeState(
    val guideHash: String,
    val snapshotAt: Long,
    val changedAt: Long,
    val programs: Int,
    val channels: Int,
) {
    /** The type as /v1/info serves it. */
    fun toJson(): JSONObject = JSONObject().put("snapshotAt", snapshotAt).put("changedAt", changedAt)
        .put("programs", programs).put("channels", channels)

    /**
     * The type as the state file keeps it: the hash under `etag`, the name the helpers up to 0.1.2 wrote it under, so
     * that the state file they left is read as it is.
     */
    fun toState(): JSONObject = toJson().put("etag", guideHash)

    companion object {
        fun fromState(o: JSONObject) = TypeState(o.getString("etag"), o.getLong("snapshotAt"), o.getLong("changedAt"),
            o.getInt("programs"), o.getInt("channels"))
    }
}

/**
 * How many rows the last read of the store gave, of every app, and how many of them were the tuner's: channels of
 * a tuner's package and a type the helper knows (Tuner.typeOfChannel), programmes of those channels.
 * Shown on the helper's screen, for a television whose copies hold channels and no programmes.
 */
class StoreRows(val channels: Int, val tunerChannels: Int, val programs: Int, val tunerPrograms: Int) {
    fun toJson(): JSONObject = JSONObject().put("channels", channels).put("tunerChannels", tunerChannels)
        .put("programs", programs).put("tunerPrograms", tunerPrograms)

    companion object {
        fun fromJson(o: JSONObject) = StoreRows(o.getInt("channels"), o.getInt("tunerChannels"), o.getInt("programs"),
            o.getInt("tunerPrograms"))
    }
}

/**
 * The copies the API answers from: one gzipped JSON file per broadcasting type, the channel list and
 * the logos per type. A copy is rebuilt in the background after the tuner's store has
 * changed and gone quiet, and kept as one generation, so a request never waits for a read of the store (a full
 * read took minutes on the X95K). Each file is replaced whole, and what is said of the types, their `changedAt`
 * among it, once every file is written: a request between the two, or after a rebuild that failed part of the way,
 * can be given a type's new guide while /v1/info still says its old `changedAt`, which costs a client one more read.
 * The state keeps the helper's version code, `version`: copies another version made are served until the next is made,
 * which is due at once (Freshness).
 * What goes wrong is told to `warn`, which on the television writes it to the log; the time is the clock's, the
 * platform's own on the television.
 */
class Snapshots(
    private val dir: File,
    private val store: Store,
    private val version: Int,
    private val warn: (String) -> Unit,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private val stateFile = File(dir, "state.json")
    private val types = HashMap<String, TypeState>()

    private val freshness = Freshness()
    val building: Boolean get() = freshness.building
    val tunerLastWrite: Long? get() = freshness.lastWrite
    @Volatile var lastBuildError: String? = null; private set
    @Volatile var storeRows: StoreRows? = null; private set

    init {
        dir.mkdirs()
        load()
    }

    val hasAnyCopy: Boolean get() = synchronized(this) { types.isNotEmpty() }

    /** Called from the content observer: the tuner wrote something. */
    fun noteChange(now: Long = clock()) = freshness.noteChange(now)

    /** True when the copies are to be made again (Freshness). */
    fun isDue(now: Long = clock()): Boolean = freshness.isDue(now, hasCopy = hasAnyCopy)

    fun rebuild(now: Long = clock()) {
        if (!freshness.begin()) return
        var done = false
        try {
            val channelRead = store.channels()
            val channels = channelRead.kept
            // Every programme of the tuner's channels, grouped by broadcasting type, as the rows the guide serves, and
            // the services of each type that have any.
            val programs = HashMap<String, JSONArray>()
            val withPrograms = HashMap<String, HashSet<Int>>()
            val programRows = store.programs(channels) {
                programs.getOrPut(it.channel.bt) { JSONArray() }.put(it.toJson())
                withPrograms.getOrPut(it.channel.bt) { HashSet() }.add(it.channel.sid)
            }
            val rows = StoreRows(channelRead.rows, channels.size, programRows, programs.values.sumOf { it.length() })
            val present = channels.map { it.bt }.toSet()
            val newTypes = HashMap<String, TypeState>()
            for (bt in Tuner.TYPES) {
                if (bt !in present) { File(dir, "guide-$bt.json.gz").delete(); File(dir, "logos-$bt.json").delete(); continue }
                val typePrograms = programs[bt] ?: JSONArray()
                val body = JSONObject().put("bt", bt).put("programs", typePrograms).toString().toByteArray()
                val hash = hashOf(body)
                val previous = synchronized(this) { types[bt] }
                writeGzip(File(dir, "guide-$bt.json.gz"), body)
                newTypes[bt] = TypeState(hash, now, if (previous?.guideHash == hash) previous.changedAt else now,
                    typePrograms.length(), channels.count { it.bt == bt })
                val logos = JSONArray()
                for (ch in channels.filter { it.bt == bt }) {
                    val png = store.logo(ch) ?: continue
                    logos.put(JSONObject().put("sid", ch.sid).put("png", Base64.encode(png)))
                }
                val logosBody = JSONObject().put("bt", bt).put("logos", logos).toString().toByteArray()
                writeAtomic(File(dir, "logos-$bt.json"), logosBody)
            }
            val list = JSONArray()
            for (ch in channels) {
                list.put(ch.toJson(hasPrograms = withPrograms[ch.bt]?.contains(ch.sid) == true))
            }
            val channelsBody = JSONObject().put("channels", list).toString().toByteArray()
            writeAtomic(File(dir, "channels.json"), channelsBody)
            synchronized(this) {
                types.clear(); types.putAll(newTypes)
                lastBuildError = null
                storeRows = rows
                save()
            }
            done = true
        } catch (e: SecurityException) {
            synchronized(this) { lastBuildError = "noPermission" }
            warn("rebuild: $e")
        } catch (e: NoAnswer) {
            synchronized(this) { lastBuildError = "noAnswer" }
            warn("rebuild: $e")
        } catch (e: Exception) {
            synchronized(this) { lastBuildError = e.javaClass.simpleName }
            warn("rebuild: $e")
        } finally {
            freshness.end(made = done)
        }
    }

    /** The gzipped guide of a type, or null when the tuner has no such type. */
    fun guide(bt: String): ByteArray? = fileOf(bt, "guide-$bt.json.gz")

    /** The channel list, or null while there is no copy. */
    fun channels(): ByteArray? = fileOf(null, "channels.json")

    /** A type's logos, or null when the tuner has no such type. */
    fun logos(bt: String): ByteArray? = fileOf(bt, "logos-$bt.json")

    /** The bytes of a file of the copies, while the state says the type `bt` is there, or any type for null. */
    private fun fileOf(bt: String?, name: String): ByteArray? {
        val there = synchronized(this) { if (bt == null) types.isNotEmpty() else bt in types }
        val file = File(dir, name)
        if (!there || !file.exists()) return null
        return file.readBytes()
    }

    fun typeStates(): Map<String, TypeState> = synchronized(this) { HashMap(types) }

    fun inflate(gz: ByteArray): ByteArray = GZIPInputStream(gz.inputStream()).use { it.readBytes() }

    /** The first half of the bytes' SHA-256 in hex, quoted, as the helpers up to 0.1.2 made their ETags. */
    private fun hashOf(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        return "\"" + digest.take(16).joinToString("") { "%02x".format(it) } + "\""
    }

    private fun writeGzip(file: File, body: ByteArray) {
        val out = ByteArrayOutputStream()
        GZIPOutputStream(out).use { it.write(body) }
        writeAtomic(file, out.toByteArray())
    }

    private fun writeAtomic(file: File, bytes: ByteArray) {
        if (!writeWhole(file, bytes)) throw java.io.IOException("rename ${file.name}.tmp")
    }

    private fun load() {
        if (!stateFile.exists()) return
        try {
            val o = JSONObject(stateFile.readText())
            val t = o.getJSONObject("types")
            for (bt in t.keys()) types[bt] = TypeState.fromState(t.getJSONObject(bt))
            // The ETags of the channels and the logos the helpers up to 0.1.2 kept beside these are not read.
            freshness.lastWrite = if (o.isNull("tunerLastWrite")) null else o.getLong("tunerLastWrite")
            storeRows = o.optJSONObject("storeRows")?.let(StoreRows::fromJson)
            // The helpers up to 0.1.2 kept no version.
            if (o.isNull("madeBy") || o.getInt("madeBy") != version) freshness.noteAnotherVersion()
        } catch (e: Exception) {
            warn("state: $e")
            types.clear()
        }
    }

    private fun save() {
        val t = JSONObject()
        for ((bt, s) in types) t.put(bt, s.toState())
        val o = JSONObject().put("types", t)
            .put("tunerLastWrite", freshness.lastWrite ?: JSONObject.NULL)
            .put("storeRows", storeRows?.toJson() ?: JSONObject.NULL)
            .put("madeBy", version)
        writeAtomic(stateFile, o.toString().toByteArray())
    }
}
