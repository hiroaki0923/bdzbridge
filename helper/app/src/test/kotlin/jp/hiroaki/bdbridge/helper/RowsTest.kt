package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertEquals
import org.junit.Test

/** The JSON a programme and a channel of the store are served as (Program, Channel). */
class RowsTest {
    private val station = channel(1, sid = 1024)

    private fun row(program: Program) = program.toJson().toString()

    @Test
    fun aProgrammeHasItsChannelsSidItsTimesAndItsTextNullWhereTheStoreHasNone() {
        val p = program(station, startMs = 1000, endMs = 2000, title = null)
        assertJson("""{"sid":1024,"startMs":1000,"endMs":2000,"title":null,"short":null,"genre":null,
            "canonicalGenre":null,"rating":null}""", row(p))
    }

    @Test
    fun aProgrammeHasEveryColumnTheStoreHas() {
        val p = program(station, startMs = 1000, endMs = 2000, title = "番組", short = "短い", long = "長い説明",
            genre = "NEWS", canonicalGenre = "NEWS", rating = "com.android.tv/ARIB/ARIB_TV_10", videoWidth = 1440,
            videoHeight = 1080, flag1 = 11, flag2 = 12, flag3 = 0x1234, flag4 = 14, data = tunersData, recordingProhibited = 1)
        assertJson("""{"sid":1024,"eid":4660,"startMs":1000,"endMs":2000,"title":"番組","short":"短い","long":"長い説明",
            "genre":"NEWS","canonicalGenre":"NEWS","rating":"com.android.tv/ARIB/ARIB_TV_10","videoWidth":1440,
            "videoHeight":1080,"flag1":11,"flag2":12,"flag4":14,"recordingProhibited":1,
            "data":"${Base64.encode(tunersData)}","siblings":[256,257],"siblingEids":[8192,8193]}""", row(p))
    }

    @Test
    fun theEventIdIsTheThirdFlagAndIsThereOnlyWhereTheStoreHasIt() {
        assertJson("""{"sid":1024,"eid":77,"startMs":1,"endMs":2,"title":"t","short":null,"genre":null,
            "canonicalGenre":null,"rating":null}""", row(program(station, startMs = 1, endMs = 2, title = "t", flag3 = 77)))
        assertJson("""{"sid":1024,"startMs":1,"endMs":2,"title":"t","short":null,"genre":null,"canonicalGenre":null,
            "rating":null,"flag1":1,"flag2":2,"flag4":4}""",
            row(program(station, startMs = 1, endMs = 2, title = "t", flag1 = 1, flag2 = 2, flag4 = 4)))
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
    fun theTunersDataGivesWhatItsArraysSay() {
        fun of(data: ByteArray) = program(station, data = data).toJson()
        val both = of(tunersData)
        assertEquals("[256,257]", both.getJSONArray("siblings").toString())
        assertEquals("[8192,8193]", both.getJSONArray("siblingEids").toString())
        // One array is the siblings alone; none, or data that cannot be read, is the data alone.
        val one = of(bytes(0x04, 0x91, 0x05, 0xa0))
        assertEquals("[5]", one.getJSONArray("siblings").toString())
        assertEquals(false, one.has("siblingEids"))
        for (data in listOf(bytes(0x04, 0x00), bytes(0xc1, 0x91, 0x05), ByteArray(0))) {
            val json = of(data)
            assertEquals(Base64.encode(data), json.getString("data"))
            assertEquals(false, json.has("siblings"))
            assertEquals(false, json.has("siblingEids"))
        }
        assertEquals("[]", of(bytes(0x90, 0x90)).getJSONArray("siblings").toString())
    }

    @Test
    fun aChannelHasWhatTheStoreHasNullWhereItHasNone() {
        val ch = channel(7, bt = "bs", sid = 101, onid = 4, tsid = 16625, number = null, name = null, serviceType = null,
            browsable = false)
        assertJson("""{"bt":"bs","sid":101,"onid":4,"tsid":16625,"number":null,"name":null,"serviceType":null,
            "browsable":false,"hasPrograms":true}""", ch.toJson(hasPrograms = true).toString())
        assertJson("""{"bt":"td","sid":1024,"onid":32736,"tsid":32736,"number":"011","name":"テスト局",
            "serviceType":"SERVICE_TYPE_AUDIO_VIDEO","browsable":true,"hasPrograms":false}""",
            station.toJson(hasPrograms = false).toString())
    }

    @Test
    fun aChannelsDataGivesItsSiblingsFromItsFirstArray() {
        val ch = channel(7, data = tunersData)
        val json = ch.toJson(hasPrograms = true)
        assertEquals(Base64.encode(tunersData), json.getString("data"))
        assertEquals("[256,257]", json.getJSONArray("siblings").toString())
        assertEquals(false, json.has("siblingEids"))
        val none = channel(8, data = bytes(0x04, 0x00)).toJson(hasPrograms = true)
        assertEquals(Base64.encode(bytes(0x04, 0x00)), none.getString("data"))
        assertEquals(false, none.has("siblings"))
    }
}
