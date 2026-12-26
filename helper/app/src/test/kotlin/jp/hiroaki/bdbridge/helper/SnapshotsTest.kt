package jp.hiroaki.bdbridge.helper

import jp.hiroaki.bdbridge.helper.Freshness.Companion.QUIET_MS
import org.json.JSONArray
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
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream

/** The copies the routes answer from (Snapshots), made from a store of the test's own into a folder of its own. */
class SnapshotsTest {
    @get:Rule val folder = TemporaryFolder()

    private val store = FakeStore()
    private val warned = ArrayList<String>()
    private val dir get() = File(folder.root, "snapshot")
    private val td1 = channel(1, Tuner.PACKAGE, bt = "td", sid = 1024)
    private val td2 = channel(2, Tuner.PACKAGE, bt = "td", sid = 1032)
    private val bs1 = channel(3, Tuner.PACKAGE, bt = "bs", sid = 101, onid = 4, tsid = 16625)
    private val logo = bytes(0x89, 0x50, 0x4e, 0x47, 1, 2, 3)

    /** The copies as the helper of the version code `version` keeps them. */
    private fun snapshots(version: Int = 4) = Snapshots(dir, store, version, { warned.add(it) }, clock = { 0 })

    private fun inflate(gz: ByteArray) = GZIPInputStream(gz.inputStream()).use { it.readBytes() }

    private fun guideOf(s: Snapshots, bt: String) = String(inflate(s.guide(bt)!!), Charsets.UTF_8)

    /** Each type's state, by meaning, as the state file keeps it. */
    private fun states(s: Snapshots) = s.typeStates().mapValues { plain(it.value.toState()) }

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
    fun aTypesGuideIsItsProgrammesInTheStoresOrderWithTheHashOfItsBytes() {
        val s = snapshots()
        s.rebuild(now = 100)
        assertEquals(hashOf(inflate(s.guide("td")!!)), s.typeStates().getValue("td").guideHash)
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
    fun aTypesLogosAreThoseItsChannelsHave() {
        val s = snapshots()
        s.rebuild(now = 100)
        assertJson("""{"bt":"td","logos":[{"sid":1024,"png":"${Base64.encode(logo)}"}]}""", s.logos("td")!!)
        assertJson("""{"bt":"bs","logos":[]}""", s.logos("bs")!!)
    }

    @Test
    fun theChannelsAreEveryChannelOfTheTunerWithWhetherItHasProgrammes() {
        // The same service ID in two types: only the type's own programmes count.
        val bs1024 = channel(4, Tuner.PACKAGE, bt = "bs", sid = 1024, onid = 4)
        store.channels = listOf(td1, td2, bs1, bs1024)
        val s = snapshots()
        s.rebuild(now = 100)
        assertJson("""{"channels":[${td1.toJson(true)},${td2.toJson(false)},${bs1.toJson(true)},${bs1024.toJson(false)}]}""",
            s.channels()!!)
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
        assertEquals(first.getValue("td").guideHash, same.getValue("td").guideHash)
        store.programs = store.programs.map { if (it.title == "c") program(td1, startMs = 3000, title = "c2") else it }
        s.rebuild(now = 300)
        val moved = s.typeStates()
        assertEquals(300L, moved.getValue("td").changedAt)
        assertNotEquals(first.getValue("td").guideHash, moved.getValue("td").guideHash)
        // The other type's guide did not change.
        assertEquals(300L, moved.getValue("bs").snapshotAt)
        assertEquals(100L, moved.getValue("bs").changedAt)
    }

    @Test
    fun theStoresRowsAreCountedOfEveryAppAndOfTheTuner() {
        store.otherChannels = 3
        store.otherPrograms = 7
        store.programs += program(channel(99, Tuner.PACKAGE, sid = 9), title = "not the tuner's")
        val s = snapshots()
        s.rebuild(now = 100)
        val rows = s.storeRows!!
        assertEquals(listOf(6, 3, 11, 3), listOf(rows.channels, rows.tunerChannels, rows.programs, rows.tunerPrograms))
        assertEquals(2, s.typeStates().getValue("td").programs)
        assertEquals(2, s.typeStates().getValue("td").channels)
        assertEquals(1, s.typeStates().getValue("bs").programs)
    }

    @Test
    fun theStateIsReadBackByNewSnapshots() {
        val s = snapshots()
        s.noteChange(50)
        s.rebuild(now = 100)
        val again = snapshots()
        assertEquals(states(s), states(again))
        assertTrue(again.hasAnyCopy)
        assertArrayEquals(s.channels()!!, again.channels()!!)
        assertArrayEquals(s.logos("td")!!, again.logos("td")!!)
        assertArrayEquals(s.guide("bs")!!, again.guide("bs")!!)
        assertEquals(50L, again.tunerLastWrite)
        assertEquals(plain(s.storeRows!!.toJson()), plain(again.storeRows!!.toJson()))
        // What a build came to is the process's own.
        assertNull(again.lastBuildError)
    }

    /** The guide a released helper (0.1.2) wrote for td: a field it served that this helper does not, so other bytes. */
    private val releasedTdGuide = """{"bt":"td","programs":[{"sid":1024,"startMs":1000,"endMs":2000,"title":"a",""" +
        """"canonicalGenre":"NEWS"}]}"""

    /** The guide any helper writes for a type with no programmes, the same bytes before and after. */
    private val emptyBsGuide = JSONObject().put("bt", "bs").put("programs", JSONArray()).toString()

    /**
     * A copy as a released helper left it: the state file in the shape the helpers up to 0.1.2 wrote, the ETags of the
     * channels and of each type's logos beside the types (and, from 0.1.1, the store's rows), with its files beside it.
     */
    private fun aReleasedHelpersCopy(withStoreRows: Boolean) {
        dir.mkdirs()
        val rows = if (withStoreRows) ""","storeRows":{"channels":3,"tunerChannels":3,"programs":1,"tunerPrograms":1}""" else ""
        File(dir, "state.json").writeText("""{"types":{
            "td":{"etag":${JSONObject.quote(hashOf(releasedTdGuide.toByteArray()))},"snapshotAt":100,"changedAt":50,"programs":1,"channels":2},
            "bs":{"etag":${JSONObject.quote(hashOf(emptyBsGuide.toByteArray()))},"snapshotAt":100,"changedAt":60,"programs":0,"channels":1}},
            "channelsEtag":"\"0123456789abcdef0123456789abcdef\"",
            "logosEtag":{"td":"\"00112233445566778899aabbccddeeff\"","bs":"\"ffeeddccbbaa99887766554433221100\""},
            "tunerLastWrite":40$rows}""")
        File(dir, "channels.json").writeText("""{"channels":[{"bt":"td","sid":1024,"serviceType":"SERVICE_TYPE_AUDIO_VIDEO"}]}""")
        File(dir, "guide-td.json.gz").writeBytes(gzip(releasedTdGuide.toByteArray()))
        File(dir, "guide-bs.json.gz").writeBytes(gzip(emptyBsGuide.toByteArray()))
        File(dir, "logos-td.json").writeText("""{"bt":"td","logos":[{"sid":1024,"hash":"aa","png":"AA=="}]}""")
        File(dir, "logos-bs.json").writeText("""{"bt":"bs","logos":[]}""")
    }

    private fun gzip(bytes: ByteArray): ByteArray =
        ByteArrayOutputStream().also { out -> GZIPOutputStream(out).use { it.write(bytes) } }.toByteArray()

    @Test
    fun aCopyAReleasedHelperLeftIsServedAsItIsUntilTheNextIsMade() {
        aReleasedHelpersCopy(withStoreRows = true)
        val s = snapshots()
        assertEquals(emptyList<String>(), warned)
        assertTrue(s.hasAnyCopy)
        assertEquals(mapOf("td" to listOf(100L, 50L, 1L, 2L), "bs" to listOf(100L, 60L, 0L, 1L)),
            s.typeStates().mapValues { (_, t) -> listOf(t.snapshotAt, t.changedAt, t.programs.toLong(), t.channels.toLong()) })
        assertArrayEquals(File(dir, "guide-td.json.gz").readBytes(), s.guide("td")!!)
        assertArrayEquals(File(dir, "channels.json").readBytes(), s.channels()!!)
        assertArrayEquals(File(dir, "logos-td.json").readBytes(), s.logos("td")!!)
        assertArrayEquals(File(dir, "logos-bs.json").readBytes(), s.logos("bs")!!)
        assertEquals(40L, s.tunerLastWrite)
        val rows = s.storeRows!!
        assertEquals(listOf(3, 3, 1, 1), listOf(rows.channels, rows.tunerChannels, rows.programs, rows.tunerPrograms))
    }

    @Test
    fun aStateFileOfTheFirstHelperWhichCountedNoRowsIsReadToo() {
        aReleasedHelpersCopy(withStoreRows = false)
        val s = snapshots()
        assertEquals(emptyList<String>(), warned)
        assertEquals(setOf("td", "bs"), s.typeStates().keys)
        assertEquals(50L, s.typeStates().getValue("td").changedAt)
        assertNull(s.storeRows)
    }

    @Test
    fun theFirstCopyMadeOverAReleasedHelpersStateMovesChangedAtOnlyWhereTheGuidesBytesChanged() {
        aReleasedHelpersCopy(withStoreRows = true)
        store.programs = listOf(program(td1, startMs = 1000, title = "a"))
        val s = snapshots()
        s.rebuild(now = 200)
        // td's guide has fewer fields than the released helper's, so other bytes; bs has none, the same bytes.
        assertEquals(200L, s.typeStates().getValue("td").changedAt)
        assertEquals(60L, s.typeStates().getValue("bs").changedAt)
        val state = JSONObject(File(dir, "state.json").readText())
        assertEquals(setOf("types", "tunerLastWrite", "storeRows", "madeBy"), state.nameSet())
        val types = state.getJSONObject("types")
        for ((bt, t) in s.typeStates()) assertEquals(t.guideHash, types.getJSONObject(bt).getString("etag"))
        assertEquals(hashOf(emptyBsGuide.toByteArray()), s.typeStates().getValue("bs").guideHash)
    }

    private fun madeBy() = JSONObject(File(dir, "state.json").readText()).getInt("madeBy")

    @Test
    fun copiesTheSameVersionMadeAreNotDueWhenTheyAreReadBack() {
        snapshots(version = 4).rebuild(now = 100)
        assertEquals(4, madeBy())
        assertFalse(snapshots(version = 4).isDue(100))
    }

    @Test
    fun copiesAnotherVersionMadeAreServedAndDueAtOnceUntilTheyAreMadeAgain() {
        // A version older than the helper's, and one newer, as where an older helper was put back.
        for ((before, after) in listOf(4 to 5, 5 to 3)) {
            val old = snapshots(before)
            old.rebuild(now = 100)
            store.programs = listOf(program(td1, title = "made again by $after"))
            val s = snapshots(after)
            assertTrue(s.isDue(100))
            assertEquals(states(old), states(s))
            assertArrayEquals(old.guide("td")!!, s.guide("td")!!)
            assertArrayEquals(old.channels()!!, s.channels()!!)
            assertArrayEquals(old.logos("td")!!, s.logos("td")!!)
            assertEquals(before, madeBy())
            s.rebuild(now = 200)
            assertFalse(s.isDue(200))
            assertEquals(after, madeBy())
            assertTrue(guideOf(s, "td").contains("made again by $after"))
            assertFalse(snapshots(after).isDue(200))
        }
    }

    @Test
    fun copiesOfAHelperThatDidNotKeepItsVersionAreDueAtOnce() {
        aReleasedHelpersCopy(withStoreRows = true)
        val s = snapshots()
        assertTrue(s.isDue(40))
        s.rebuild(now = 200)
        assertFalse(s.isDue(200))
    }

    @Test
    fun aRebuildThatFailsLeavesAnotherVersionsCopiesDue() {
        snapshots(version = 4).rebuild(now = 100)
        store.failure = NoAnswer("channel")
        val s = snapshots(version = 5)
        s.rebuild(now = 200)
        assertEquals("noAnswer", s.lastBuildError)
        assertTrue(s.isDue(200))
        assertEquals(4, madeBy())
        assertTrue(snapshots(version = 5).isDue(200))
    }

    @Test
    fun aStateThatIsNotJsonGivesNoCopiesAndIsWarnedOf() {
        dir.mkdirs()
        File(dir, "state.json").writeText("not json")
        File(dir, "channels.json").writeText("""{"channels":[]}""")
        val s = snapshots()
        assertFalse(s.hasAnyCopy)
        assertTrue(s.typeStates().isEmpty())
        // The files left beside it are not served on their own.
        assertNull(s.channels())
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
        assertArrayEquals(guide, s.guide("td")!!)
        assertArrayEquals(channels, s.channels()!!)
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
    fun aTypeAFailedBuildWroteFilesForIsNotServedUntilABuildEnds() {
        store.channels = listOf(td1, td2)
        store.programs = listOf(program(td1, startMs = 1000, title = "a"))
        val s = snapshots()
        s.rebuild(now = 100)
        // bs comes, and the build that writes its guide and its logos fails after them, at the channels.
        store.channels = listOf(td1, td2, bs1)
        File(dir, "channels.json").delete()
        File(dir, "channels.json").mkdirs()
        File(dir, "channels.json/inside").writeText("x")
        s.noteChange(200)
        s.rebuild(now = 300)
        assertEquals("IOException", s.lastBuildError)
        assertTrue(File(dir, "guide-bs.json.gz").exists())
        assertTrue(File(dir, "logos-bs.json").exists())
        assertEquals(setOf("td"), s.typeStates().keys)
        assertNull(s.guide("bs"))
        assertNull(s.logos("bs"))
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
