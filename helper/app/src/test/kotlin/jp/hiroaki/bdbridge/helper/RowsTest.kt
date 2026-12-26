package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertEquals
import org.junit.Test

/** The JSON a programme and a channel of the store are served as (Program, Channel). */
class RowsTest {
    private val station = channel(1, Tuner.PACKAGE, sid = 1024)

    private fun row(program: Program) = program.toJson().toString()

    @Test
    fun aProgrammeHasItsChannelsSidItsTimesAndItsTextNullWhereTheStoreHasNone() {
        val p = program(station, startMs = 1000, endMs = 2000, title = null)
        assertJson("""{"sid":1024,"startMs":1000,"endMs":2000,"title":null,"short":null,"genre":null,"rating":null}""",
            row(p))
    }

    @Test
    fun aProgrammeHasEachFieldTheGuideServesAndNoOther() {
        val p = program(station, startMs = 1000, endMs = 2000, title = "番組", short = "短い", long = "長い説明",
            genre = "NEWS", rating = "com.android.tv/ARIB/ARIB_TV_10", flag2 = 12, flag3 = 0x1234, data = tunersData)
        assertJson("""{"sid":1024,"eid":4660,"startMs":1000,"endMs":2000,"title":"番組","short":"短い","long":"長い説明",
            "genre":"NEWS","rating":"com.android.tv/ARIB/ARIB_TV_10","flag2":12,"siblings":[256,257]}""", row(p))
    }

    @Test
    fun theEventIdIsTheStoresOwnColumnWhereTheThirdFlagIsEmpty() {
        fun eid(flag3: Long?, eventId: Long?): Any? =
            program(station, flag3 = flag3, eventId = eventId).toJson().opt("eid")
        assertEquals(4660L, eid(flag3 = null, eventId = 4660))
        assertEquals(77L, eid(flag3 = 77, eventId = 4660))
        assertEquals(77L, eid(flag3 = 77, eventId = null))
        // A third flag that is there is served as it is, whatever it says.
        assertEquals(0L, eid(flag3 = 0, eventId = 4660))
        // The column's 0 is none.
        assertEquals(null, eid(flag3 = null, eventId = 0))
        assertEquals(null, eid(flag3 = null, eventId = -1))
        assertEquals(null, eid(flag3 = null, eventId = null))
    }

    @Test
    fun theEventIdIsTheThirdFlagAndIsThereOnlyWhereTheStoreHasIt() {
        assertJson("""{"sid":1024,"eid":77,"startMs":1,"endMs":2,"title":"t","short":null,"genre":null,"rating":null}""",
            row(program(station, startMs = 1, endMs = 2, title = "t", flag3 = 77)))
        assertJson("""{"sid":1024,"startMs":1,"endMs":2,"title":"t","short":null,"genre":null,"rating":null,"flag2":2}""",
            row(program(station, startMs = 1, endMs = 2, title = "t", flag2 = 2)))
    }

    @Test
    fun aLongDescriptionThatBeginsWithTheShortOneAndABlankLineGivesOnlyTheRest() {
        val json = program(station, short = "出演は", long = "出演は\n\n山田\n\n田中").toJson()
        assertEquals("山田\n\n田中", json.getString("longTail"))
        assertEquals(false, json.has("long"))
        assertEquals("出演は", json.getString("short"))
        assertEquals("", program(station, short = "s", long = "s\n\n").toJson().getString("longTail"))
    }

    @Test
    fun anyOtherLongDescriptionIsGivenWhole() {
        for ((short, long) in listOf(null to "s\n\nrest", "" to "\n\nrest", "s" to "s\nrest", "s" to "srest",
            "s" to "rest\n\ns", "s" to "s")) {
            val json = program(station, short = short, long = long).toJson()
            assertEquals("$short / $long", long, json.getString("long"))
            assertEquals("$short / $long", false, json.has("longTail"))
        }
    }

    @Test
    fun noLongDescriptionGivesNeither() {
        val json = program(station, short = "s", long = null).toJson()
        assertEquals(false, json.has("long"))
        assertEquals(false, json.has("longTail"))
    }

    @Test
    fun theTunersDataGivesTheSiblingsOfItsFirstArrayAndIsNotServedItself() {
        fun of(data: ByteArray) = program(station, data = data).toJson()
        val text = setOf("sid", "startMs", "endMs", "title", "short", "genre", "rating")
        // Of the two arrays, the first is the siblings; the second, their event IDs, is not served, nor is the data.
        val both = of(tunersData)
        assertEquals("[256,257]", both.getJSONArray("siblings").toString())
        assertEquals(text + "siblings", both.nameSet())
        assertEquals("[5]", of(bytes(0x04, 0x91, 0x05, 0xa0)).getJSONArray("siblings").toString())
        // No array, or data that cannot be read, gives no siblings.
        for (data in listOf(bytes(0x04, 0x00), bytes(0xc1, 0x91, 0x05), ByteArray(0))) {
            assertEquals(text, of(data).nameSet())
        }
        assertEquals("[]", of(bytes(0x90, 0x90)).getJSONArray("siblings").toString())
    }

    /** The 2026 tuner's data of a programme shown on services 1024, 1025 and 1026, as the main one's row has it. */
    private val onThree = bytes(0x22, 0x13, 0x2A, 0x06, 0x80, 0x08, 0x81, 0x08, 0x82, 0x08,
        0x32, 0x09, 0x92, 0xA4, 0x01, 0x92, 0xA4, 0x01, 0x92, 0xA4, 0x01)

    /** The same programme as a sub-channel's row has it: service 1024 and its event, 21010. */
    private val onTheMain = bytes(0x22, 0x09, 0x2A, 0x02, 0x80, 0x08, 0x32, 0x03, 0x92, 0xA4, 0x01)

    private val main2026 = channel(1, Tuner.JP_TUNER_PACKAGE, sid = 1024)
    private val sub2026 = channel(2, Tuner.JP_TUNER_PACKAGE, sid = 1025)
    private val text = setOf("sid", "startMs", "endMs", "title", "short", "genre", "rating")

    @Test
    fun aMainServicesRowOfThe2026TunerHasItsSiblingsAndNoFlag() {
        val json = program(main2026, eventId = 21010, data = onThree).toJson()
        assertEquals("[1024,1025,1026]", json.getJSONArray("siblings").toString())
        assertEquals(text + "eid" + "siblings", json.nameSet())
    }

    @Test
    fun aSubChannelsCopyOfThe2026TunerHasItsParentAndTheFlagOfACopy() {
        assertJson("""{"sid":1025,"eid":21010,"startMs":1,"endMs":2,"title":"t","short":null,"genre":null,
            "rating":null,"flag2":1,"siblings":[1024]}""",
            row(program(sub2026, startMs = 1, endMs = 2, title = "t", eventId = 21010, data = onTheMain)))
        // By the event ID the row is served with, the third flag where there is one.
        assertEquals(1L, program(sub2026, flag3 = 21010, eventId = 5, data = onTheMain).toJson().getLong("flag2"))
    }

    @Test
    fun aRowWhoseParentsEventIsAnotherHasItsSiblingsAndNoFlag() {
        for (eventId in listOf(21011L, null)) {
            val json = program(sub2026, eventId = eventId, data = onTheMain).toJson()
            assertEquals("$eventId", "[1024]", json.getJSONArray("siblings").toString())
            assertEquals("$eventId", false, json.has("flag2"))
        }
    }

    @Test
    fun aRowOfThe2026TunerWhoseDataHasNeitherFieldHasNeither() {
        for (data in listOf(bytes(0x08, 0x80, 0x08), ByteArray(0), null)) {
            assertEquals(text, program(sub2026, data = data).toJson().nameSet())
        }
    }

    @Test
    fun theFlagTheStoreHasOnA2026RowIsServedAsItIs() {
        for (flag2 in listOf(0L, 1L, 2L)) {
            assertEquals(flag2, program(sub2026, flag2 = flag2, eventId = 21010, data = onTheMain).toJson().getLong("flag2"))
            assertEquals(flag2, program(main2026, flag2 = flag2, eventId = 21010, data = onThree).toJson().getLong("flag2"))
        }
    }

    @Test
    fun messagePackOnThe2026TunerGivesNoSiblingsAndNoFlag() {
        // The first two hold an array where they are read as MessagePack.
        for (data in listOf(tunersData, bytes(0x91, 0x05))) {
            assertEquals(text, program(sub2026, data = data).toJson().nameSet())
        }
        // The same bytes on the X95K's tuner's channel, which is given no flag of a copy either.
        val json = program(station, data = bytes(0x91, 0x05), eventId = 21010).toJson()
        assertEquals("[5]", json.getJSONArray("siblings").toString())
        assertEquals(false, json.has("flag2"))
    }

    @Test
    fun aChannelHasWhatTheStoreHasNullWhereItHasNone() {
        val ch = channel(7, Tuner.PACKAGE, bt = "bs", sid = 101, onid = 4, tsid = 16625, number = null, name = null, browsable = false)
        assertJson("""{"bt":"bs","sid":101,"onid":4,"tsid":16625,"number":null,"name":null,"browsable":false,
            "hasPrograms":true}""", ch.toJson(hasPrograms = true).toString())
        assertJson("""{"bt":"td","sid":1024,"onid":32736,"tsid":32736,"number":"011","name":"テスト局","browsable":true,
            "hasPrograms":false}""", station.toJson(hasPrograms = false).toString())
        // Which tuner wrote it is not served.
        assertEquals(station.toJson(hasPrograms = false).toString(),
            channel(1, Tuner.JP_TUNER_PACKAGE, sid = 1024).toJson(hasPrograms = false).toString())
    }
}
