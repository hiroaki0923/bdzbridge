package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.ByteArrayOutputStream

/** The reading of the varints in the 2026 tuner's `internal_provider_data` (Protobuf). */
class ProtobufTest {
    private fun read(vararg b: Int) = Protobuf.varints(bytes(*b), 4, 5)

    /** Field 4 as a message of the given bytes, at most 127 of them. */
    private fun inFour(vararg b: Int) = intArrayOf(0x22, b.size, *b)

    /** A varint, then a string, then field 4 holding the services in 5 and their events in 6, then a varint. */
    private val shownOnThree = bytes(
        0x08, 0x05, 0x12, 0x03, 0x61, 0x62, 0x63,
        0x22, 0x13,
        0x2A, 0x06, 0x80, 0x08, 0x81, 0x08, 0x82, 0x08,
        0x32, 0x09, 0x92, 0xA4, 0x01, 0x92, 0xA4, 0x01, 0x92, 0xA4, 0x01,
        0x38, 0x01)

    /** Field 4 holding one service and its event. */
    private val shownOnOne = bytes(0x22, 0x09, 0x2A, 0x02, 0x80, 0x08, 0x32, 0x03, 0x92, 0xA4, 0x01)

    @Test
    fun theListsAtTheirPathsAreReadWhole() {
        assertEquals(listOf(1024L, 1025L, 1026L), Protobuf.varints(shownOnThree, 4, 5))
        assertEquals(listOf(21010L, 21010L, 21010L), Protobuf.varints(shownOnThree, 4, 6))
        assertEquals(listOf(1024L), Protobuf.varints(shownOnOne, 4, 5))
        assertEquals(listOf(21010L), Protobuf.varints(shownOnOne, 4, 6))
        assertEquals(listOf(5L), Protobuf.varints(shownOnThree, 1))
    }

    @Test
    fun unpackedValuesAreTakenAndPackedOnesWithThemInTheirOrder() {
        assertEquals(listOf(1L, 2L), read(*inFour(0x28, 0x01, 0x28, 0x02)))
        assertEquals(listOf(1L, 2L, 3L, 4L), read(*inFour(0x28, 0x01, 0x2A, 0x02, 0x02, 0x03, 0x28, 0x04)))
    }

    @Test
    fun aValueIsReadUpToTheTenBytesOfALong() {
        assertEquals(listOf(-1L), read(*inFour(0x28, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01)))
        assertEquals(listOf(Long.MAX_VALUE), read(*inFour(0x2A, 0x09, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x7f)))
    }

    @Test
    fun aLengthAndATagOfMoreThanOneByteAreRead() {
        // Field 100, a string of 200 bytes, before field 4.
        val long = ByteArrayOutputStream()
        long.write(bytes(0xA2, 0x06, 0xC8, 0x01))
        long.write(ByteArray(200) { 0x7f })
        long.write(shownOnOne)
        assertEquals(listOf(1024L), Protobuf.varints(long.toByteArray(), 4, 5))
    }

    @Test
    fun fieldsOfTheOtherKindsAreSkipped() {
        val fixed64 = intArrayOf(0x09, 1, 2, 3, 4, 5, 6, 7, 8)
        val fixed32 = intArrayOf(0x15, 1, 2, 3, 4)
        assertEquals(listOf(7L), read(*fixed64, *fixed32, *inFour(*fixed64, *fixed32, 0x28, 0x07), *fixed32))
        // The list's own field as one of them is not a value of it.
        assertEquals(listOf(7L), read(*inFour(0x2D, 1, 2, 3, 4, 0x28, 0x07)))
    }

    @Test
    fun theFirstMessageInFieldFourIsTheOneRead() {
        assertEquals(listOf(1L), read(*inFour(0x28, 0x01), *inFour(0x28, 0x02)))
        // A field 4 that is no message comes before it.
        assertEquals(listOf(2L), read(0x20, 0x09, *inFour(0x28, 0x02)))
        // The first message has no list, and the second is not looked in.
        assertNull(read(*inFour(0x08, 0x01), *inFour(0x28, 0x02)))
    }

    @Test
    fun aWireTypeNotReadEndsItWithNoList() {
        for (type in listOf(3, 4, 6, 7)) {
            assertNull("$type before", read(0x08 or type, *inFour(0x28, 0x01)))
            assertNull("$type after", read(*inFour(0x28, 0x01), 0x08 or type))
            assertNull("$type within", read(*inFour(0x28, 0x01, 0x08 or type)))
        }
    }

    @Test
    fun whatDoesNotReadWholeGivesNoListAndNotAPartOfOne() {
        val list = inFour(0x28, 0x01)
        val elevenBytes = IntArray(10) { 0x80 } + 0x00
        for ((name, after) in listOf(
            "a tag cut short" to intArrayOf(0x80),
            "a varint with no value" to intArrayOf(0x08),
            "a varint cut short" to intArrayOf(0x08, 0x80),
            "an overlong varint" to intArrayOf(0x08, *elevenBytes),
            "an overlong tag" to elevenBytes,
            "no length" to intArrayOf(0x12),
            "a length past the end" to intArrayOf(0x12, 0x02, 0x61),
            "a length of no size" to intArrayOf(0x12, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01),
            "64 bits cut short" to intArrayOf(0x09, 1, 2, 3, 4, 5, 6, 7),
            "32 bits cut short" to intArrayOf(0x0D, 1, 2, 3),
            "a tag of field 0" to intArrayOf(0x00, 0x01),
        )) {
            assertNull("$name, after the list", read(*list, *after))
            assertNull("$name, within the message", read(*inFour(0x28, 0x01, *after)))
        }
        assertNull("the message past the end", read(0x22, 0x05, 0x28, 0x01))
        assertNull("a packed varint cut short", read(*inFour(0x28, 0x01, 0x2A, 0x02, 0x02, 0x80)))
        assertNull("a packed varint overlong", read(*inFour(0x2A, 0x0B, *elevenBytes)))
    }

    @Test
    fun aPathThatIsNotThereGivesNoList() {
        assertNull("no field 4", read(0x08, 0x05, 0x2A, 0x01, 0x01))
        assertNull("field 4 with no field 5", read(*inFour(0x32, 0x01, 0x01)))
        assertNull("field 4 a varint", read(0x20, 0x05))
        assertNull("nothing", Protobuf.varints(ByteArray(0), 4, 5))
        assertNull("a path of no fields", Protobuf.varints(bytes(0x08, 0x05)))
        assertEquals("a path of no fields", false, Protobuf.has(bytes(0x08, 0x05)))
    }

    @Test
    fun anEmptyPackedFieldIsAnEmptyList() {
        assertEquals(emptyList<Long>(), read(*inFour(0x2A, 0x00)))
    }

    @Test
    fun aFieldIsThereWhetherOrNotItReadsAsAList() {
        assertEquals(true, Protobuf.has(shownOnOne, 4, 6))
        assertEquals(true, Protobuf.has(bytes(*inFour(0x32, 0x01, 0x80)), 4, 6))
        assertEquals(false, Protobuf.has(bytes(*inFour(0x2A, 0x01, 0x01)), 4, 6))
        assertEquals(false, Protobuf.has(bytes(0x08, 0x05), 4, 6))
    }
}
