package jp.hiroaki.bdbridge.helper

import jp.hiroaki.bdbridge.helper.Freshness.Companion.QUIET_MS
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.zip.GZIPInputStream

/** The copies the routes answer from (Snapshots), made from a store of the test's own into a folder of its own. */
class SnapshotsTest {
    @get:Rule val folder = TemporaryFolder()

    private val store = FakeStore()
    private val warned = ArrayList<String>()
    private val dir get() = File(folder.root, "snapshot")
    private val td1 = channel(1, bt = "td", sid = 1024)
    private val td2 = channel(2, bt = "td", sid = 1032)
    private val bs1 = channel(3, bt = "bs", sid = 101, onid = 4, tsid = 16625)
    private val logo = bytes(0x89, 0x50, 0x4e, 0x47, 1, 2, 3)

    private fun snapshots(clock: () -> Long = { 0 }) = Snapshots(dir, store, { warned.add(it) }, clock)

    private fun inflate(gz: ByteArray) = GZIPInputStream(gz.inputStream()).use { it.readBytes() }

    private fun guideOf(s: Snapshots, bt: String) = String(inflate(s.guide(bt)!!.first), Charsets.UTF_8)

    /** Each type's state, by meaning. */
    private fun states(s: Snapshots) = s.typeStates().mapValues { plain(it.value.toJson()) }

    @Before
    fun aTelevisionWithTwoTypes() {
        store.channels = listOf(td1, td2, bs1)
        store.programs = listOf(program(td1, startMs = 1000, title = "a"), program(bs1, startMs = 2000, title = "b"),
            program(td1, startMs = 3000, title = "c"))
        store.logos = mapOf(td1.id to logo)
    }

    @Test
    fun theFilesAreWrittenForTheTypesPresentAndNoOthers() {
        val s = snapshots()
        s.rebuild(now = 100)
        assertEquals(setOf("state.json", "channels.json", "guide-td.json.gz", "logos-td.json", "guide-bs.json.gz",
            "logos-bs.json"), dir.list()!!.toSet())
        assertEquals(setOf("td", "bs"), s.typeStates().keys)
        assertTrue(s.hasAnyCopy)
        assertNull(s.guide("cs"))
        assertNull(s.logos("cs"))
    }

    @Test
    fun theFilesOfATypeNoLongerPresentAreDeleted() {
        val s = snapshots()
        s.rebuild(now = 100)
        store.channels = listOf(td1, td2)
        s.rebuild(now = 200)
        assertEquals(setOf("state.json", "channels.json", "guide-td.json.gz", "logos-td.json"), dir.list()!!.toSet())
        assertEquals(setOf("td"), s.typeStates().keys)
        assertNull(s.guide("bs"))
    }

    @Test
    fun aTypesGuideIsItsProgrammesInTheStoresOrderWithTheETagOfItsBytes() {
        val s = snapshots()
        s.rebuild(now = 100)
        val (gz, etag) = s.guide("td")!!
        assertEquals(etagOf(inflate(gz)), etag)
        assertJson("""{"bt":"td","programs":[${program(td1, startMs = 1000, title = "a").toJson()},
            ${program(td1, startMs = 3000, title = "c").toJson()}]}""", guideOf(s, "td"))
        assertJson("""{"bt":"bs","programs":[${program(bs1, startMs = 2000, title = "b").toJson()}]}""", guideOf(s, "bs"))
    }

    @Test
    fun aTypeWithChannelsAndNoProgrammesHasAnEmptyGuide() {
        store.programs = emptyList()
        val s = snapshots()
        s.rebuild(now = 100)
        assertJson("""{"bt":"td","programs":[]}""", guideOf(s, "td"))
        assertEquals(0, s.typeStates().getValue("td").programs)
        assertEquals(2, s.typeStates().getValue("td").channels)
    }

    @Test
    fun aTypesLogosAreThoseItsChannelsHaveWithTheirHashes() {
        val s = snapshots()
        s.rebuild(now = 100)
        val (body, etag) = s.logos("td")!!
        assertEquals(etagOf(body), etag)
        assertJson("""{"bt":"td","logos":[{"sid":1024,"hash":"${sha256(logo).take(32)}","png":"${Base64.encode(logo)}"}]}""", body)
        assertJson("""{"bt":"bs","logos":[]}""", s.logos("bs")!!.first)
    }

    @Test
    fun theChannelsAreEveryChannelOfTheTunerWithWhetherItHasProgrammes() {
        // The same service ID in two types: only the type's own programmes count.
        val bs1024 = channel(4, bt = "bs", sid = 1024, onid = 4)
        store.channels = listOf(td1, td2, bs1, bs1024)
        val s = snapshots()
        s.rebuild(now = 100)
        val (body, etag) = s.channels()!!
        assertEquals(etagOf(body), etag)
        assertJson("""{"channels":[${td1.toJson(true)},${td2.toJson(false)},${bs1.toJson(true)},${bs1024.toJson(false)}]}""", body)
    }

    @Test
    fun aChannelsDataAndSiblingsAreInTheChannels() {
        val withData = channel(5, bt = "td", sid = 2048, data = tunersData)
        store.channels = listOf(withData)
        val s = snapshots()
        s.rebuild(now = 100)
        val served = JSONObject(String(s.channels()!!.first)).getJSONArray("channels").getJSONObject(0)
        assertEquals(Base64.encode(tunersData), served.getString("data"))
        assertEquals("[256,257]", served.getJSONArray("siblings").toString())
        assertFalse(served.getBoolean("hasPrograms"))
    }

    @Test
    fun aTypesChangedAtIsKeptWhileItsGuideIsTheSameAndMovesWhenItChanges() {
        val s = snapshots()
        s.rebuild(now = 100)
        val first = s.typeStates()
        s.rebuild(now = 200)
        val same = s.typeStates()
        assertEquals(200L, same.getValue("td").snapshotAt)
        assertEquals(100L, same.getValue("td").changedAt)
        assertEquals(first.getValue("td").etag, same.getValue("td").etag)
        store.programs = store.programs.map { if (it.title == "c") program(td1, startMs = 3000, title = "c2") else it }
        s.rebuild(now = 300)
        val moved = s.typeStates()
        assertEquals(300L, moved.getValue("td").changedAt)
        assertNotEquals(first.getValue("td").etag, moved.getValue("td").etag)
        // The other type's guide did not change.
        assertEquals(300L, moved.getValue("bs").snapshotAt)
        assertEquals(100L, moved.getValue("bs").changedAt)
    }

    @Test
    fun theStoresRowsAreCountedOfEveryAppAndOfTheTuner() {
        store.otherChannels = 3
        store.otherPrograms = 7
        store.programs += program(channel(99, sid = 9), title = "not the tuner's")
        val s = snapshots()
        s.rebuild(now = 100)
        val rows = s.storeRows!!
        assertEquals(listOf(6, 3, 11, 3), listOf(rows.channels, rows.tunerChannels, rows.programs, rows.tunerPrograms))
        assertEquals(2, s.typeStates().getValue("td").programs)
        assertEquals(2, s.typeStates().getValue("td").channels)
        assertEquals(1, s.typeStates().getValue("bs").programs)
    }

    @Test
    fun theTimeABuildTookIsTheClocks() {
        var t = 0L
        val s = snapshots(clock = { t += 125; t })
        s.rebuild(now = 100)
        assertEquals(125L, s.lastBuildMs)
    }

    @Test
    fun theStateIsReadBackByNewSnapshots() {
        val s = snapshots()
        s.noteChange(50)
        s.rebuild(now = 100)
        val again = snapshots()
        assertEquals(states(s), states(again))
        assertTrue(again.hasAnyCopy)
        assertEquals(s.channels()!!.second, again.channels()!!.second)
        assertArrayEquals(s.channels()!!.first, again.channels()!!.first)
        assertEquals(s.logos("td")!!.second, again.logos("td")!!.second)
        assertEquals(s.guide("bs")!!.second, again.guide("bs")!!.second)
        assertEquals(50L, again.tunerLastWrite)
        assertEquals(plain(s.storeRows!!.toJson()), plain(again.storeRows!!.toJson()))
        // What a build came to is the process's own.
        assertNull(again.lastBuildMs)
        assertNull(again.lastBuildError)
    }

    @Test
    fun aStateThatIsNotJsonGivesNoCopiesAndIsWarnedOf() {
        dir.mkdirs()
        File(dir, "state.json").writeText("not json")
        val s = snapshots()
        assertFalse(s.hasAnyCopy)
        assertTrue(s.typeStates().isEmpty())
        assertTrue(warned.single(), warned.single().startsWith("state: "))
        assertTrue(s.isDue(0))
    }

    /** A read that fails leaves the copies as they were and says why; the copies are behind as before it. */
    private fun aReadThatFailsLeavesTheOldCopies(failure: Exception, inPrograms: Boolean, said: String) {
        val s = snapshots()
        s.rebuild(now = 100)
        val states = states(s)
        val guide = s.guide("td")!!
        val channels = s.channels()!!
        val rows = plain(s.storeRows!!.toJson())
        store.channels = listOf(td1)
        store.programs = listOf(program(td1, title = "new"))
        store.failure = failure
        store.failPrograms = inPrograms
        s.noteChange(200)
        s.rebuild(now = 300)
        assertEquals(said, s.lastBuildError)
        assertEquals(states, states(s))
        assertArrayEquals(guide.first, s.guide("td")!!.first)
        assertEquals(guide.second, s.guide("td")!!.second)
        assertArrayEquals(channels.first, s.channels()!!.first)
        assertTrue(s.guide("bs") != null)
        assertEquals(rows, plain(s.storeRows!!.toJson()))
        assertEquals(listOf("rebuild: $failure"), warned)
        assertFalse(s.building)
        // Freshness was told that nothing was made: the change at 200 is still to be taken in.
        assertFalse(s.isDue(200 + QUIET_MS - 1))
        assertTrue(s.isDue(200 + QUIET_MS))
        // The next read that works clears it.
        store.failure = null
        s.rebuild(now = 400)
        assertNull(s.lastBuildError)
        assertEquals(setOf("td"), s.typeStates().keys)
    }

    @Test
    fun aCopyThatCannotBeRenamedIntoPlaceFailsTheBuildAsAnIOException() {
        val s = snapshots()
        s.rebuild(now = 100)
        val states = states(s)
        File(dir, "channels.json").delete()
        File(dir, "channels.json").mkdirs()
        File(dir, "channels.json/inside").writeText("x")
        s.noteChange(200)
        s.rebuild(now = 300)
        assertEquals("IOException", s.lastBuildError)
        assertEquals(listOf("rebuild: java.io.IOException: rename channels.json.tmp"), warned)
        assertEquals(states, states(s))
        assertTrue(s.isDue(200 + QUIET_MS))
    }

    @Test
    fun aReadRefusedForWantOfThePermissionLeavesTheOldCopies() =
        aReadThatFailsLeavesTheOldCopies(SecurityException("READ_TV_LISTINGS"), inPrograms = false, said = "noPermission")

    @Test
    fun aReadTheStoreGaveNoAnswerToLeavesTheOldCopies() =
        aReadThatFailsLeavesTheOldCopies(NoAnswer("program"), inPrograms = true, said = "noAnswer")

    @Test
    fun aReadThatFailsOtherwiseLeavesTheOldCopiesAndSaysWhatItWas() =
        aReadThatFailsLeavesTheOldCopies(IllegalStateException("cursor"), inPrograms = true, said = "IllegalStateException")
}
