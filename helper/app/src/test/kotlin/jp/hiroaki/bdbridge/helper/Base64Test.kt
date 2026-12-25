package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertEquals
import org.junit.Test
import kotlin.random.Random

/** The helper's own Base64 (Base64), against the JDK's, which the helper cannot use on Android 7. */
class Base64Test {
    private val standard = java.util.Base64.getEncoder()
    private val urlSafe = java.util.Base64.getUrlEncoder().withoutPadding()

    /** Every length to 64 bytes, so that each of the three endings is met many times, of every byte value. */
    private val samples: List<ByteArray> = (0..64).map { n -> ByteArray(n) { (it * 37 + n * 11).toByte() } } +
        listOf(ByteArray(256) { it.toByte() }, ByteArray(3) { -1 }, ByteArray(2) { -1 }, ByteArray(1) { -1 })

    /** Random bytes of random lengths, the same every run. */
    private val random: List<ByteArray> = Random(20261225).let { r -> List(500) { r.nextBytes(r.nextInt(0, 300)) } }

    @Test
    fun theStandardFormIsTheJdksWithPadding() {
        for (bytes in samples + random) assertEquals("${bytes.size} bytes", standard.encodeToString(bytes), Base64.encode(bytes))
    }

    @Test
    fun theUrlSafeFormIsTheJdksWithNoPadding() {
        for (bytes in samples + random) assertEquals("${bytes.size} bytes", urlSafe.encodeToString(bytes), Base64.encodeUrlSafe(bytes))
    }

    @Test
    fun aTokensThirtyTwoBytesHaveNoPaddingAndNoLineBreak() {
        // 0xff thirty-two times is 256 ones: forty-two characters of six ones, then four ones and two zeros.
        assertEquals("_".repeat(42) + "8", Base64.encodeUrlSafe(ByteArray(32) { -1 }))
    }
}
