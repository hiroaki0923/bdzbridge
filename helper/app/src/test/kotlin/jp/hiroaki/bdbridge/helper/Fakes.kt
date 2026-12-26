package jp.hiroaki.bdbridge.helper

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import java.security.MessageDigest

/**
 * A guide store of the test's own (Store): the tuner's channels and programmes it is given, as many rows of other
 * apps besides as it is told, and the logos by channel. `failure` is thrown by the read of the channels or, with
 * `failPrograms`, by the read of the programmes once it has handed them all over.
 */
class FakeStore : Store {
    var channels: List<Channel> = emptyList()
    var programs: List<Program> = emptyList()
    var logos: Map<Long, ByteArray> = emptyMap()
    var otherChannels = 0
    var otherPrograms = 0
    var failure: Exception? = null
    var failPrograms = false

    override fun channels(): Read<List<Channel>> {
        if (!failPrograms) failure?.let { throw it }
        return Read(channels, channels.size + otherChannels)
    }

    override fun programs(channels: List<Channel>, each: (Program) -> Unit): Int {
        val ids = channels.map { it.id }.toSet()
        programs.filter { it.channel.id in ids }.forEach(each)
        if (failPrograms) failure?.let { throw it }
        return programs.size + otherPrograms
    }

    override fun logo(channel: Channel): ByteArray? = logos[channel.id]
}

/** A television whose answers the test sets (Television). */
class FixedTelevision : Television {
    var permission = true
    var tuner = true
    var clock = 1_766_000_000_000L
    var started: Long? = 1_765_999_000_000L
    override val helperVersion = "9.8.7"
    override fun hasListingsPermission() = permission
    override fun tunerInstalled() = tuner
    override fun now() = clock
    override fun timeZone() = "Asia/Tokyo"
    override fun bootedAt() = 1_765_990_000_000L
    override fun startedAt() = started
    override fun freeSpace() = 4_000_000_000L
}

fun channel(
    id: Long,
    bt: String = "td",
    sid: Int = 1024,
    onid: Int = 0x7FE0,
    tsid: Int = 0x7FE0,
    number: String? = "011",
    name: String? = "テスト局",
    serviceType: String? = "SERVICE_TYPE_AUDIO_VIDEO",
    browsable: Boolean = true,
    data: ByteArray? = null,
) = Channel(id, bt, sid, onid, tsid, number, name, serviceType, browsable, data)

fun program(
    channel: Channel,
    startMs: Long = 1_766_000_000_000L,
    endMs: Long = startMs + 30 * 60 * 1000L,
    title: String? = "ニュース",
    short: String? = null,
    long: String? = null,
    genre: String? = null,
    canonicalGenre: String? = null,
    rating: String? = null,
    videoWidth: Int? = null,
    videoHeight: Int? = null,
    flag1: Long? = null,
    flag2: Long? = null,
    flag3: Long? = null,
    flag4: Long? = null,
    data: ByteArray? = null,
    recordingProhibited: Int? = null,
) = Program(channel, title, startMs, endMs, short, long, genre, canonicalGenre, rating, videoWidth, videoHeight,
    flag1, flag2, flag3, flag4, data, recordingProhibited)

fun bytes(vararg b: Int) = ByteArray(b.size) { b[it].toByte() }

/** The tuner's data as the X95K writes it: 4, event 0x1234, 0, 3, -1, [0x100, 0x101], [0x2000, 0x2001], "". */
val tunersData = bytes(
    0x04, 0xcd, 0x12, 0x34, 0x00, 0x03, 0xff,
    0x92, 0xcd, 0x01, 0x00, 0xcd, 0x01, 0x01,
    0x92, 0xcd, 0x20, 0x00, 0xcd, 0x20, 0x01,
    0xa0)

/**
 * A JSON value as plain Kotlin, so that two compare by meaning: an object as a map, whatever the order of its names, an
 * array as a list, null as null. Written with what the platform's org.json has too, which the tests are compiled
 * against.
 */
fun plain(value: Any?): Any? = when (value) {
    is JSONObject -> value.keys().asSequence().associateWith { plain(value.get(it)) }
    is JSONArray -> (0 until value.length()).map { plain(value.get(it)) }
    JSONObject.NULL -> null
    is Int -> value.toLong()
    else -> value
}

/** The names of a JSON object. */
fun JSONObject.nameSet(): Set<String> = keys().asSequence().toSet()

/** Two JSON objects alike in meaning: the same names with the same values, in whatever order. */
fun assertJson(expected: String, actual: String) = assertEquals(plain(JSONObject(expected)), plain(JSONObject(actual)))

fun assertJson(expected: String, actual: ByteArray) = assertJson(expected, String(actual, Charsets.UTF_8))

fun sha256(bytes: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

/** The ETag the helper gives a body: the first half of its SHA-256, quoted. */
fun etagOf(bytes: ByteArray) = "\"" + sha256(bytes).take(32) + "\""
