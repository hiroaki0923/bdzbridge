package jp.hiroaki.bdbridge.helper

import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.zip.GZIPInputStream

/** The helper's routes (Api), over copies made from a store of the test's own, and a television whose answers it sets. */
class ApiTest {
    @get:Rule val folder = TemporaryFolder()

    private val store = FakeStore()
    private val tv = FixedTelevision()
    private val td = channel(1, bt = "td", sid = 1024)
    private lateinit var snapshots: Snapshots
    private lateinit var devices: Devices
    private lateinit var api: Api

    @Before
    fun setUp() {
        store.channels = listOf(td)
        store.programs = listOf(program(td, title = "a"))
        store.logos = mapOf(td.id to bytes(1, 2, 3))
        snapshots = Snapshots(File(folder.root, "snapshot"), store, {}, clock = { 0 })
        devices = Devices(File(folder.root, "devices.json"), {})
        api = Api(snapshots, devices, tv)
    }

    private fun register(): String {
        val code = devices.showCode(tv.clock)!!
        return (devices.redeem(code, "phone", tv.clock) as Pairing.Granted).token
    }

    private fun ask(method: String, path: String, token: String? = null, vararg headers: Pair<String, String>, body: String = "") =
        api.handle(Request(method, path, (headers.toList() + listOfNotNull(token?.let { "authorization" to "Bearer $it" })).toMap(),
            body.toByteArray()))

    private fun get(path: String, token: String? = null, vararg headers: Pair<String, String>) = ask("GET", path, token, *headers)

    private fun pair(body: String) = ask("POST", "/v1/pair", body = body)

    private fun assertError(status: Int, error: String, answer: Response) {
        assertEquals(status, answer.status)
        assertJson("""{"error":"$error"}""", answer.body)
    }

    private fun inflate(gz: ByteArray) = GZIPInputStream(gz.inputStream()).use { it.readBytes() }

    @Test
    fun pingNeedsNoTokenAndSaysTheAppItsApiAndItsVersion() {
        val answer = get("/ping")
        assertEquals(200, answer.status)
        assertJson("""{"app":"recbridge-helper","api":[1],"version":"9.8.7"}""", answer.body)
        assertEquals(200, ask("HEAD", "/ping").status)
        assertEquals(200, ask("POST", "/ping").status)
    }

    @Test
    fun aMethodOtherThanGetHeadOrPostIs405BeforeAnythingElse() {
        for ((method, path) in listOf("PUT" to "/ping", "DELETE" to "/v1/info", "OPTIONS" to "/nothing", "get" to "/ping")) {
            assertError(405, "methodNotAllowed", ask(method, path))
        }
    }

    @Test
    fun pairingIsByPostAlone() {
        assertError(405, "methodNotAllowed", get("/v1/pair"))
        assertError(405, "methodNotAllowed", ask("HEAD", "/v1/pair"))
    }

    @Test
    fun everythingElseUnderV1Is401WithoutARegisteredToken() {
        snapshots.rebuild(now = 100)
        register()
        val refused = listOf(null, "authorization" to "Bearer nope", "authorization" to "Basic abc", "authorization" to "Bearer",
            "authorization" to "")
        for (path in listOf("/v1/info", "/v1/channels", "/v1/guide/td", "/v1/logos/td", "/v1/nothing", "/v1/guide/xx")) {
            for (header in refused) {
                val answer = if (header == null) get(path) else get(path, null, header)
                assertError(401, "unauthorized", answer)
            }
        }
    }

    @Test
    fun theTokenIsTakenAfterBearerInAnyCase() {
        val token = register()
        for (value in listOf("Bearer $token", "bearer $token", "BEARER $token", "Bearer   $token  ")) {
            assertEquals(value, 200, get("/v1/info", null, "authorization" to value).status)
        }
    }

    @Test
    fun aPathNotServedIs404NotFound() {
        val token = register()
        for (path in listOf("/", "/nothing", "/v1", "/ping/")) assertError(404, "notFound", get(path))
        assertError(404, "notFound", get("/v1/nothing", token))
    }

    @Test
    fun aPairingWithTheCodeShownGivesATokenTheDeviceItsApiAndItsVersion() {
        val code = devices.showCode(tv.clock)!!
        val answer = pair("""{"code":"$code","label":"居間の iPad"}""")
        assertEquals(200, answer.status)
        val json = JSONObject(String(answer.body))
        val device = devices.list().single()
        assertJson("""{"token":"${json.getString("token")}","deviceId":"${device.id}","api":[1],"version":"9.8.7"}""", answer.body)
        assertEquals("居間の iPad", device.label)
        assertEquals(tv.clock, device.createdAt)
        assertEquals(200, get("/v1/info", json.getString("token")).status)
    }

    @Test
    fun aPairingWithTheCodeShownThatTheFileDoesNotTakeIs500AndTheSameOnceItCanBeWrittenGivesAToken() {
        // A folder where the file's bytes are written before they are renamed into place, so that they cannot be.
        val beside = File(folder.root, "devices.json.tmp").apply { mkdirs() }
        File(beside, "inside").writeText("x")
        val code = devices.showCode(tv.clock)!!
        val body = """{"code":"$code","label":"a"}"""
        assertError(500, "internal", pair(body))
        assertTrue(devices.list().isEmpty())
        beside.deleteRecursively()
        val answer = pair(body)
        assertEquals(200, answer.status)
        assertEquals(200, get("/v1/info", JSONObject(String(answer.body)).getString("token")).status)
    }

    @Test
    fun aRequestWhoseLastUseTheFileDoesNotTakeIsAnsweredAllTheSame() {
        val token = register()
        File(folder.root, "devices.json.tmp").mkdirs()
        File(folder.root, "devices.json.tmp/inside").writeText("x")
        assertEquals(200, get("/v1/info", token).status)
        assertEquals(tv.clock, devices.list().single().lastUsedAt)
    }

    @Test
    fun aPairingThatIsNotJsonOrHasNoCodeOfSixDigitsIs400AndIsNotCounted() {
        val code = devices.showCode(tv.clock)!!
        for (body in listOf("", "not json", "[]", "{}", """{"code":"12345"}""", """{"code":"1234567"}""", """{"code":"12345a"}""")) {
            assertError(400, "badRequest", pair(body))
        }
        assertEquals(200, pair("""{"code":"$code","label":"a"}""").status)
    }

    @Test
    fun aCodeOfDigitsOtherThanTheAsciiOnesIs400AndNeitherCountsNorEndsTheCodeShown() {
        val code = devices.showCode(tv.clock)!!
        // Digits Char.isDigit takes that the television never shows: the code shown in full-width digits,
        // Arabic-Indic and Devanagari ones, and one full-width digit among ASCII ones.
        val others = listOf(code.map { it + 0xFEE0 }.joinToString(""), "١٢٣٤٥٦", "१२३४५६", "12345６")
        assertTrue("set up wrong: a code is not six digits", others.all { it.length == 6 && it.all(Char::isDigit) })
        repeat(Devices.MAX_FAILURES) {
            for (other in others) assertError(400, "badRequest", pair("""{"code":"$other","label":"a"}"""))
        }
        assertEquals(200, pair("""{"code":"$code","label":"a"}""").status)
    }

    @Test
    fun aPairingWithNoCodeShownIs403NoCodeAndAWrongOne403BadCode() {
        assertError(403, "noCode", pair("""{"code":"123456"}"""))
        val code = devices.showCode(tv.clock)!!
        assertError(403, "badCode", pair("""{"code":"${if (code == "000000") "000001" else "000000"}"}"""))
        tv.clock += Devices.CODE_LIFETIME_MS
        assertError(403, "noCode", pair("""{"code":"$code"}"""))
    }

    @Test
    fun theFifthWrongCodeIs429LockedWithRetryAfterTenMinutesAndSoIsTheRightOneMeanwhile() {
        val code = devices.showCode(tv.clock)!!
        val wrong = """{"code":"${if (code == "000000") "000001" else "000000"}"}"""
        repeat(4) { assertError(403, "badCode", pair(wrong)) }
        for (answer in listOf(pair(wrong), pair("""{"code":"$code"}"""))) {
            assertError(429, "locked", answer)
            assertEquals(mapOf("Retry-After" to "600"), answer.headers)
        }
    }

    @Test
    fun infoSaysWhatTheTelevisionAndTheCopiesSay() {
        val token = register()
        tv.started = null
        assertJson("""{"helperVersion":"9.8.7","api":[1],"features":[],"listingsPermission":true,"tunerInstalled":true,
            "now":${tv.clock},"timeZone":"Asia/Tokyo","bootedAt":1765990000000,"startedAt":null,"building":false,
            "lastBuildMs":null,"lastBuildError":null,"tunerLastWrite":null,"storeRows":null,"freeSpace":4000000000,
            "types":{}}""", get("/v1/info", token).body)
        tv.started = 1_765_999_000_000L
        tv.permission = false
        tv.tuner = false
        snapshots.noteChange(50)
        snapshots.rebuild(now = 100)
        val etag = snapshots.guide("td")!!.second
        assertJson("""{"helperVersion":"9.8.7","api":[1],"features":[],"listingsPermission":false,"tunerInstalled":false,
            "now":${tv.clock},"timeZone":"Asia/Tokyo","bootedAt":1765990000000,"startedAt":1765999000000,"building":false,
            "lastBuildMs":0,"lastBuildError":null,"tunerLastWrite":50,
            "storeRows":{"channels":1,"tunerChannels":1,"programs":1,"tunerPrograms":1},"freeSpace":4000000000,
            "types":{"td":{"etag":${JSONObject.quote(etag)},"snapshotAt":100,"changedAt":100,"programs":1,"channels":1}}}""",
            get("/v1/info", token).body)
    }

    @Test
    fun theChannelsAreServedWithTheirETagAnd304ForIt() {
        val token = register()
        snapshots.rebuild(now = 100)
        val (body, etag) = snapshots.channels()!!
        val answer = get("/v1/channels", token)
        assertEquals(200, answer.status)
        assertArrayEquals(body, answer.body)
        assertEquals(mapOf("ETag" to etag), answer.headers)
        assertNull(answer.encoding)
        val same = get("/v1/channels", token, "if-none-match" to etag)
        assertEquals(304, same.status)
        assertEquals(0, same.body.size)
        assertEquals(mapOf("ETag" to etag), same.headers)
        assertEquals(200, get("/v1/channels", token, "if-none-match" to "\"other\"").status)
    }

    @Test
    fun aGuideIsSentGzippedToAClientThatAcceptsItAndInflatedToOneThatDoesNot() {
        val token = register()
        snapshots.rebuild(now = 100)
        val (gz, etag) = snapshots.guide("td")!!
        val zipped = get("/v1/guide/td", token, "accept-encoding" to "gzip")
        assertEquals(200, zipped.status)
        assertEquals("gzip", zipped.encoding)
        assertArrayEquals(gz, zipped.body)
        assertEquals(mapOf("ETag" to etag), zipped.headers)
        val inflated = get("/v1/guide/td", token, "accept-encoding" to "deflate")
        assertEquals(200, inflated.status)
        assertNull(inflated.encoding)
        assertArrayEquals(inflate(gz), inflated.body)
        assertEquals(mapOf("ETag" to etag), inflated.headers)
        assertJson("""{"bt":"td","programs":[${program(td, title = "a").toJson()}]}""", inflated.body)
        val same = get("/v1/guide/td", token, "if-none-match" to etag, "accept-encoding" to "gzip")
        assertEquals(304, same.status)
        assertEquals(mapOf("ETag" to etag), same.headers)
        assertNull(same.encoding)
    }

    @Test
    fun aTypesLogosAreServedWithTheirETagAnd304ForIt() {
        val token = register()
        snapshots.rebuild(now = 100)
        val (body, etag) = snapshots.logos("td")!!
        val answer = get("/v1/logos/td", token)
        assertEquals(200, answer.status)
        assertArrayEquals(body, answer.body)
        assertEquals(mapOf("ETag" to etag), answer.headers)
        assertEquals(304, get("/v1/logos/td", token, "if-none-match" to etag).status)
    }

    @Test
    fun aTypeThatIsNoTypeOrThatTheTelevisionDoesNotHaveIs404NoSuchType() {
        val token = register()
        for (path in listOf("/v1/guide/xx", "/v1/guide/", "/v1/guide/td/x", "/v1/logos/xx")) {
            assertError(404, "noSuchType", get(path, token))
        }
        snapshots.rebuild(now = 100)
        for (path in listOf("/v1/guide/bs", "/v1/logos/bs", "/v1/guide/cs4k", "/v1/guide/TD")) {
            assertError(404, "noSuchType", get(path, token))
        }
    }

    @Test
    fun withNoCopyYetTheCopiesAre503WithWhyInOrderAndRetryAfterAMinute() {
        val token = register()
        for ((permission, tuner, why) in listOf(Triple(false, false, "noPermission"), Triple(false, true, "noPermission"),
            Triple(true, false, "noTuner"), Triple(true, true, "building"))) {
            tv.permission = permission
            tv.tuner = tuner
            for (path in listOf("/v1/channels", "/v1/guide/td", "/v1/logos/td")) {
                val answer = get(path, token)
                assertError(503, why, answer)
                assertEquals("$path $why", mapOf("Retry-After" to "60"), answer.headers)
            }
        }
        assertTrue(snapshots.typeStates().isEmpty())
    }

    @Test
    fun aRebuildOverAStoreWithNoTunerChannelLeavesNoCopySoTheCopiesAre503BuildingAndInfoHasNoType() {
        val token = register()
        store.channels = emptyList()
        store.programs = emptyList()
        store.otherChannels = 2
        snapshots.rebuild(now = 100)
        assertFalse(snapshots.hasAnyCopy)
        assertTrue(snapshots.typeStates().isEmpty())
        // Nothing is building then, and the answer is the same as before the first copy.
        for (path in listOf("/v1/channels", "/v1/guide/td", "/v1/logos/td")) {
            val answer = get(path, token)
            assertError(503, "building", answer)
            assertEquals(path, mapOf("Retry-After" to "60"), answer.headers)
        }
        val info = get("/v1/info", token)
        assertEquals(200, info.status)
        assertJson("""{"helperVersion":"9.8.7","api":[1],"features":[],"listingsPermission":true,"tunerInstalled":true,
            "now":${tv.clock},"timeZone":"Asia/Tokyo","bootedAt":1765990000000,"startedAt":1765999000000,"building":false,
            "lastBuildMs":0,"lastBuildError":null,"tunerLastWrite":null,
            "storeRows":{"channels":2,"tunerChannels":0,"programs":0,"tunerPrograms":0},"freeSpace":4000000000,
            "types":{}}""", info.body)
    }
}
