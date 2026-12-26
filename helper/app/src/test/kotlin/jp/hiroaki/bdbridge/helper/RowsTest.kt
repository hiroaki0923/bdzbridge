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

    @Test
    fun aProgrammeOfThe2026TunersChannelHasNoSiblingsWhateverItsDataHolds() {
        val ofThe2026Tuner = channel(1, Tuner.JP_TUNER_PACKAGE, sid = 1024)
        val text = setOf("sid", "startMs", "endMs", "title", "short", "genre", "rating")
        // The first two hold an array where they are read as MessagePack; the third is a protobuf field, 1: 1024.
        for (data in listOf(tunersData, bytes(0x91, 0x05), bytes(0x08, 0x80, 0x08), ByteArray(0), null)) {
            assertEquals(text, program(ofThe2026Tuner, data = data).toJson().nameSet())
        }
        // The same bytes on the X95K's tuner's channel.
        assertEquals("[5]", program(station, data = bytes(0x91, 0x05)).toJson().getJSONArray("siblings").toString())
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
