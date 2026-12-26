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

    @Test
    fun onlyTheX95KsTunersDataHoldsTheSiblingsAsMessagePack() {
        assertEquals(true, Tuner.siblingsInData(tuner))
        assertEquals(false, Tuner.siblingsInData(jpTuner))
    }

    @Test
    fun theTwoTunersAreThePackagesTaken() {
        assertEquals(listOf(tuner, jpTuner), Tuner.PACKAGES)
    }
}
