package jp.hiroaki.bdbridge.helper

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.junit.runners.Parameterized
import java.io.File

/**
 * The samples of the helper's answers that the app's tests read as well (docs/port/helper.json, whose `about` says how
 * it is written): each is made here from the inputs it names, through the routes (Api), and compared with the sample
 * by meaning. What the sample leaves out is asserted to be there, and not empty, before it is taken away. A key the
 * file has that this does not know fails, so that a misspelt one is not passed over. The build names the file
 * (`recbridge.contract`, app/build.gradle.kts).
 */
@RunWith(Parameterized::class)
class ContractTest(private val name: String) {
    @get:Rule val folder = TemporaryFolder()

    companion object {
        private val file = File(System.getProperty("recbridge.contract") ?: "../../docs/port/helper.json")
        private val samples: JSONObject by lazy { JSONObject(file.readText()) }

        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun names(): List<String> {
            val answers = samples.getJSONArray("answers")
            val names = (0 until answers.length()).map { answers.getJSONObject(it).getString("name") }
            assertEquals("a name is used twice", names.toSet().size, names.size)
            return names
        }

        /** Six digits other than `code`, which a registration is refused for as the wrong code. */
        private fun another(code: String?) = if (code == "000000") "000001" else "000000"

        /** A token no registration gave. */
        private const val UNREGISTERED = "nobody-was-given-this"
    }

    /** The sample's television (Television), as its `television` says. */
    private class SampleTelevision(private val o: JSONObject) : Television {
        override val helperVersion: String = o.getString("helperVersion")
        override fun hasListingsPermission() = o.getBoolean("listingsPermission")
        override fun tunerInstalled() = o.getBoolean("tunerInstalled")
        override fun now() = o.getLong("now")
        override fun timeZone(): String = o.getString("timeZone")
        override fun bootedAt() = o.getLong("bootedAt")
        override fun startedAt() = if (o.isNull("startedAt")) null else o.getLong("startedAt")
        override fun freeSpace() = o.getLong("freeSpace")
    }

    @Test
    fun theHelperAnswersAsTheSampleSays() {
        val sample = sample()
        sample.hasOnly("name", "given", "request", "answer")
        val given = given(sample.optJSONObject("given"))
        val television = SampleTelevision(given.getJSONObject("television"))
        val store = store(given.getJSONObject("store"))
        val snapshots = Snapshots(File(folder.root, "snapshot"), store, {}, clock = { 0 })
        val copy = given.getJSONObject("copy").hasExactly("tunerWroteAt", "madeAt", "storeRefuses")
        if (copy.getBoolean("storeRefuses")) store.failure = SecurityException("READ_TV_LISTINGS not held")
        copy.long("tunerWroteAt")?.let { snapshots.noteChange(it) }
        copy.long("madeAt")?.let { snapshots.rebuild(now = it) }
        val devices = Devices(File(folder.root, "devices.json"), warn = {})

        val request = sample.getJSONObject("request").hasOnly("method", "path", "token", "body")
        val headers = HashMap<String, String>()
        when (val token = request.optString("token", "")) {
            "" -> {}
            "registered" -> {
                val code = devices.showCode(television.now())!!
                val granted = devices.redeem(code, "phone", television.now()) as Pairing.Granted
                headers["authorization"] = "Bearer ${granted.token}"
            }
            "unregistered" -> headers["authorization"] = "Bearer $UNREGISTERED"
            else -> broken("no such token as $token")
        }
        val shown = if (given.getBoolean("codeShown")) devices.showCode(television.now()) else null
        repeat(given.getInt("wrongCodesBefore")) { devices.redeem(another(shown), "phone", television.now()) }
        val body = request.optJSONObject("body")?.let { JSONObject(it.toString()) }?.let { sent ->
            when (sent.optString("code")) {
                "<the code shown>" -> sent.put("code", shown ?: broken("the code shown, with none shown"))
                "<another code>" -> sent.put("code", another(shown))
            }
            sent.toString().toByteArray()
        } ?: ByteArray(0)

        val answer = Api(snapshots, devices, television).handle(
            Request(request.getString("method"), request.getString("path"), headers, body))

        val expected = sample.getJSONObject("answer").hasOnly("status", "headers", "body", "leftOut")
        val leftOut = (expected.optJSONObject("leftOut") ?: JSONObject()).hasOnly("headers", "body")
        assertEquals(name, expected.getInt("status"), answer.status)
        assertNull("$name: sent compressed to a client that does not accept it", answer.encoding)
        val answeredHeaders = HashMap(answer.headers)
        for (header in leftOut.strings("headers")) {
            assertTrue("$name: no $header header", answeredHeaders.remove(header)?.isNotEmpty() == true)
        }
        assertEquals(name, plain(expected.optJSONObject("headers") ?: JSONObject()), answeredHeaders)
        var answered = plain(JSONObject(String(answer.body, Charsets.UTF_8)))
        for (path in leftOut.strings("body")) answered = without(answered, path.split('.'), path)
        assertEquals(name, plain(expected.getJSONObject("body")), answered)
    }

    private fun sample(): JSONObject {
        val answers = samples.getJSONArray("answers")
        return (0 until answers.length()).map { answers.getJSONObject(it) }.single { it.getString("name") == name }
    }

    /** What every sample is given, with what this one is given in its place; its television's fields one by one. */
    private fun given(own: JSONObject?): JSONObject {
        val given = JSONObject(samples.getJSONObject("given").toString())
            .hasExactly("television", "store", "copy", "codeShown", "wrongCodesBefore")
        if (own == null) return given
        own.hasOnly("television", "store", "copy", "codeShown", "wrongCodesBefore")
        for (key in own.keys()) {
            if (key == "television") {
                val television = given.getJSONObject("television")
                val changed = own.getJSONObject("television")
                for (field in changed.keys()) {
                    assertTrue("$name: the television has no $field", television.has(field))
                    television.put(field, changed.get(field))
                }
            } else {
                given.put(key, own.get(key))
            }
        }
        given.getJSONObject("television").hasExactly("helperVersion", "listingsPermission", "tunerInstalled", "now",
            "timeZone", "bootedAt", "startedAt", "freeSpace")
        return given
    }

    /** The guide store the sample gives: its channels by their ids, their programmes, their logos, and others' rows. */
    private fun store(o: JSONObject): FakeStore {
        o.hasExactly("channels", "programs", "logos", "otherApps")
        val channels = o.objects("channels").map {
            it.hasExactly("id", "bt", "sid", "onid", "tsid", "number", "name", "serviceType", "browsable", "data")
            Channel(it.getLong("id"), it.getString("bt"), it.getInt("sid"), it.getInt("onid"), it.getInt("tsid"),
                it.string("number"), it.string("name"), it.string("serviceType"), it.getBoolean("browsable"),
                it.bytes("data"))
        }
        val byId = channels.associateBy { it.id }
        fun channel(o: JSONObject) = byId[o.getLong("channel")] ?: broken("no channel ${o.getLong("channel")}")
        val programs = o.objects("programs").map {
            it.hasExactly("channel", "title", "startMs", "endMs", "short", "long", "genre", "canonicalGenre", "rating",
                "videoWidth", "videoHeight", "flag1", "flag2", "flag3", "flag4", "data", "recordingProhibited")
            Program(channel(it), it.string("title"), it.getLong("startMs"), it.getLong("endMs"), it.string("short"),
                it.string("long"), it.string("genre"), it.string("canonicalGenre"), it.string("rating"), it.int("videoWidth"),
                it.int("videoHeight"), it.long("flag1"), it.long("flag2"), it.long("flag3"), it.long("flag4"),
                it.bytes("data"), it.int("recordingProhibited"))
        }
        val others = o.getJSONObject("otherApps").hasExactly("channels", "programs")
        return FakeStore().also { store ->
            store.channels = channels
            store.programs = programs
            store.logos = o.objects("logos").associate { it.hasExactly("channel", "png"); channel(it).id to it.bytes("png")!! }
            store.otherChannels = others.getInt("channels")
            store.otherPrograms = others.getInt("programs")
        }
    }

    /**
     * `value` with what `path` names taken away: a name of an object, or `*` for every item of a list. What is taken
     * away is to be there, and a string that is not empty.
     */
    private fun without(value: Any?, path: List<String>, whole: String): Any? {
        val step = path.first()
        val rest = path.drop(1)
        if (step == "*") return (value as? List<*> ?: broken("$whole: not a list")).map { without(it, rest, whole) }
        @Suppress("UNCHECKED_CAST")
        val map = value as? Map<String, Any?> ?: broken("$whole: not an object")
        if (rest.isNotEmpty()) return map + (step to without(map[step], rest, whole))
        val taken = map[step]
        assertTrue("$name: $whole is not there, or empty", taken is String && taken.isNotEmpty())
        return map - step
    }

    private fun broken(why: String): Nothing = throw AssertionError("$name: $why")

    private fun JSONObject.hasOnly(vararg names: String): JSONObject = also {
        val unknown = keys().asSequence().toSet() - names.toSet()
        assertTrue("$name: unknown $unknown", unknown.isEmpty())
    }

    private fun JSONObject.hasExactly(vararg names: String): JSONObject = also {
        assertEquals(name, names.toSet(), keys().asSequence().toSet())
    }

    private fun JSONObject.objects(key: String): List<JSONObject> = getJSONArray(key).let { a -> (0 until a.length()).map { a.getJSONObject(it) } }
    private fun JSONObject.strings(key: String): List<String> =
        (optJSONArray(key) ?: JSONArray()).let { a -> (0 until a.length()).map { a.getString(it) } }
    private fun JSONObject.string(key: String): String? = if (isNull(key)) null else getString(key)
    private fun JSONObject.long(key: String): Long? = if (isNull(key)) null else getLong(key)
    private fun JSONObject.int(key: String): Int? = if (isNull(key)) null else getInt(key)
    private fun JSONObject.bytes(key: String): ByteArray? = string(key)?.let { java.util.Base64.getDecoder().decode(it) }
}
