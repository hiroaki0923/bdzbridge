package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The tuners' types (Tuner): by an input's name, by a channel's network ID, and which of the two each tuner goes by. */
class TunerTest {
    private val tuner = "com.sony.dtv.tvinput.tuner"
    private val jpTuner = "com.sony.dtv.tvinput.jptuner"
    private val jpInput = "$jpTuner/.tis.JpTvInputService/HW0"

    @Test
    fun eachOfTheX95KsInputsGivesItsType() {
        assertEquals("td", Tuner.typeOf("$tuner/.JpTerrTunerInputService"))
        assertEquals("bs", Tuner.typeOf("$tuner/.JpBsTunerInputService"))
        assertEquals("cs", Tuner.typeOf("$tuner/.JpCsTunerInputService"))
        assertEquals("bs4k", Tuner.typeOf("$tuner/.JpShvBsTunerInputService"))
        assertEquals("cs4k", Tuner.typeOf("$tuner/.JpShvCsTunerInputService"))
    }

    @Test
    fun anInputNamedInFullGivesTheSameType() {
        assertEquals("bs", Tuner.typeOf("$tuner/$tuner.JpBsTunerInputService"))
        assertEquals("bs4k", Tuner.typeOf("$tuner/$tuner.JpShvBsTunerInputService"))
    }

    @Test
    fun theAdvancedTypesAreNotTakenForTheOthersTheirNamesHold() {
        assertEquals("bs4k", Tuner.typeOf("JpShvBsTuner"))
        assertEquals("cs4k", Tuner.typeOf("JpShvCsTuner"))
    }

    @Test
    fun anInputOfNoTypeTheHelperServesGivesNone() {
        assertNull(Tuner.typeOf("$tuner/.JpSkpTunerInputService"))
        assertNull(Tuner.typeOf("com.example.streaming/.ChannelInputService"))
        assertNull(Tuner.typeOf(""))
        assertNull(Tuner.typeOf(null))
    }

    @Test
    fun theNetworkIdsAribAllocatesGiveTheirTypes() {
        assertEquals("bs", Tuner.typeOfNetwork(0x0004))
        assertEquals("cs", Tuner.typeOfNetwork(0x0006))
        assertEquals("cs", Tuner.typeOfNetwork(0x0007))
        assertEquals("bs4k", Tuner.typeOfNetwork(0x000B))
        assertEquals("cs4k", Tuner.typeOfNetwork(0x000C))
    }

    @Test
    fun terrestrialIsTheWholeRangeAndNothingOutsideIt() {
        assertEquals("td", Tuner.typeOfNetwork(0x7880))
        assertEquals("td", Tuner.typeOfNetwork(0x7C00))
        assertEquals("td", Tuner.typeOfNetwork(0x7FE8))
        assertNull(Tuner.typeOfNetwork(0x787F))
        assertNull(Tuner.typeOfNetwork(0x7FE9))
    }

    @Test
    fun otherNetworkIdsGiveNone() {
        // SKY PerfecTV!'s premium service, U-Satellite, multimedia broadcasting, IP broadcasting, and none.
        for (onid in listOf(0x0001, 0x0003, 0x0005, 0x000A, 0x0200, 0x7780, 0)) {
            assertNull("0x%04X".format(onid), Tuner.typeOfNetwork(onid))
        }
    }

    @Test
    fun theX95KsTunersChannelsGoByTheInputsNameAlone() {
        for (onid in listOf(0x7FE0, 0x0004, 0x0006, 0, null)) {
            assertEquals("bs", Tuner.typeOfChannel(tuner, "$tuner/.JpBsTunerInputService", onid))
            assertNull(Tuner.typeOfChannel(tuner, "$tuner/.JpSkpTunerInputService", onid))
            assertNull(Tuner.typeOfChannel(tuner, null, onid))
        }
    }

    @Test
    fun the2026TunersOneInputGivesEachTypeByTheChannelsNetworkId() {
        assertEquals("td", Tuner.typeOfChannel(jpTuner, jpInput, 0x7FE0))
        assertEquals("bs", Tuner.typeOfChannel(jpTuner, jpInput, 0x0004))
        assertEquals("cs", Tuner.typeOfChannel(jpTuner, jpInput, 0x0006))
        assertEquals("cs", Tuner.typeOfChannel(jpTuner, jpInput, 0x0007))
        assertEquals("bs4k", Tuner.typeOfChannel(jpTuner, jpInput, 0x000B))
        assertEquals("cs4k", Tuner.typeOfChannel(jpTuner, jpInput, 0x000C))
        assertEquals("bs", Tuner.typeOfChannel(jpTuner, null, 0x0004))
    }

    @Test
    fun anInputOfThe2026TunerWhoseNameSaysATypeGoesByItsName() {
        assertEquals("bs", Tuner.typeOfChannel(jpTuner, "$jpTuner/.JpBsTunerInputService", 0x7FE0))
        assertEquals("bs", Tuner.typeOfChannel(jpTuner, "$jpTuner/.JpBsTunerInputService", null))
    }

    @Test
    fun aChannelOfThe2026TunerWithNoNetworkIdOrOneOfNoTypeIsNotTaken() {
        for (onid in listOf(null, 0, 0x0001, 0x000A, 0x787F, 0x7FE9)) {
            assertNull("$onid", Tuner.typeOfChannel(jpTuner, jpInput, onid))
        }
    }

    @Test
    fun aChannelOfAnotherPackageOrOfNoneIsNotTaken() {
        for (other in listOf("com.example.streaming", "$tuner.other", "", null)) {
            assertNull("$other", Tuner.typeOfChannel(other, "$tuner/.JpBsTunerInputService", 0x0004))
            assertNull("$other", Tuner.typeOfChannel(other, jpInput, 0x0004))
        }
    }

    /** The 2026 tuner's data: field 4 with the services in 5 and, where given, their events in 6, packed. */
    private fun protobuf(services: List<Long>, events: List<Long>? = null): ByteArray {
        fun varint(value: Long): List<Int> =
            if (value in 0..0x7f) listOf(value.toInt()) else listOf((value.toInt() and 0x7f) or 0x80) + varint(value ushr 7)
        fun field(tag: Int, payload: List<Int>) = listOf(tag) + varint(payload.size.toLong()) + payload
        var message = field(0x2A, services.flatMap(::varint))
        if (events != null) message = message + field(0x32, events.flatMap(::varint))
        return bytes(*field(0x22, message).toIntArray())
    }

    @Test
    fun theX95KsTunersDataGivesItsSiblingsAsMessagePack() {
        assertEquals(listOf(0x100, 0x101), Tuner.siblings(tuner, tunersData))
        assertEquals(listOf(5), Tuner.siblings(tuner, bytes(0x04, 0x91, 0x05, 0xa0)))
        assertEquals(emptyList<Any?>(), Tuner.siblings(tuner, bytes(0x90, 0x90)))
        assertNull(Tuner.siblings(tuner, bytes(0x04, 0x00)))
    }

    @Test
    fun the2026TunersDataGivesItsSiblingsAsProtobuf() {
        assertEquals(listOf(1024, 1025, 1026), Tuner.siblings(jpTuner, protobuf(listOf(1024, 1025, 1026))))
        assertNull(Tuner.siblings(jpTuner, bytes(0x08, 0x05)))
    }

    @Test
    fun neitherTunersDataIsReadAsTheOthers() {
        // MessagePack on the 2026 tuner, and protobuf on the X95K's.
        assertNull(Tuner.siblings(jpTuner, tunersData))
        assertNull(Tuner.siblings(jpTuner, bytes(0x91, 0x05)))
        assertNull(Tuner.siblings(tuner, protobuf(listOf(1024))))
    }

    @Test
    fun anotherPackagesDataGivesNoSiblings() {
        for (other in listOf("com.example.streaming", "$tuner.other", "")) {
            assertNull(other, Tuner.siblings(other, tunersData))
            assertNull(other, Tuner.siblings(other, protobuf(listOf(1024))))
        }
    }

    @Test
    fun aServiceIdOutOfAnIntGivesNoSiblings() {
        assertEquals(listOf(Int.MAX_VALUE), Tuner.siblings(jpTuner, protobuf(listOf(Int.MAX_VALUE.toLong()))))
        assertNull(Tuner.siblings(jpTuner, protobuf(listOf(1024, Int.MAX_VALUE + 1L))))
        assertNull(Tuner.siblings(jpTuner, protobuf(listOf(-1))))
    }

    /** The service a row of service 1025 and event 21010 is a copy of. */
    private fun copyOf(data: ByteArray, eid: Long? = 21010, packageName: String = jpTuner) =
        Tuner.copyOf(packageName, 1025, eid, data)

    @Test
    fun aRowOfOneServiceNotItsOwnWithItsOwnEventIsACopy() {
        assertEquals(1024, copyOf(protobuf(listOf(1024), listOf(21010))))
        assertEquals(1024, copyOf(protobuf(listOf(1024))))
    }

    @Test
    fun aRowWhoseParentsEventIsAnotherIsNoCopy() {
        assertNull(copyOf(protobuf(listOf(1024), listOf(21011))))
        assertNull(copyOf(protobuf(listOf(1024), listOf(21010, 21010))))
        assertNull(copyOf(protobuf(listOf(1024), emptyList())))
        // A list of events that is there and does not read whole: one varint cut short.
        assertNull(copyOf(bytes(0x22, 0x07, 0x2A, 0x02, 0x80, 0x08, 0x32, 0x01, 0x92)))
    }

    @Test
    fun aRowOfItsOwnServiceOrSeveralOrNoneOrWithNoEventIdIsNoCopy() {
        assertNull(copyOf(protobuf(listOf(1025), listOf(21010))))
        assertNull(copyOf(protobuf(listOf(1024, 1025), listOf(21010, 21010))))
        assertNull(copyOf(protobuf(emptyList(), emptyList())))
        assertNull(copyOf(bytes(0x08, 0x05)))
        assertNull(copyOf(protobuf(listOf(1024), listOf(21010)), eid = null))
        assertNull(copyOf(protobuf(listOf(1024)), eid = null))
    }

    @Test
    fun onlyARowOfThe2026TunerIsSaidToBeACopy() {
        assertNull(copyOf(bytes(0x91, 0xcd, 0x04, 0x00), packageName = tuner))
        assertNull(copyOf(protobuf(listOf(1024)), packageName = tuner))
        assertNull(copyOf(protobuf(listOf(1024)), packageName = "com.example.streaming"))
    }

    @Test
    fun theTwoTunersAreThePackagesTaken() {
        assertEquals(listOf(tuner, jpTuner), Tuner.PACKAGES)
    }
}
