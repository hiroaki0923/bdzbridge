package jp.hiroaki.bdbridge.helper

/**
 * Base64 in the two forms the helper writes, with no line breaks: the standard alphabet with padding (the logos and
 * the tuner's data in the copies) and the URL-safe one with none (a token). The helper's own: java.util.Base64 came
 * to Android with 8.0 and the helper installs from 7.0, and the platform's android.util.Base64 is not there on the
 * computer, where the copies and the registration are tested (Base64Test compares this with java.util.Base64).
 */
object Base64 {
    private const val STANDARD = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    private const val URL_SAFE = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"

    /** The standard alphabet, padded with `=`. */
    fun encode(bytes: ByteArray): String = encode(bytes, STANDARD, pad = true)

    /** The URL-safe alphabet (`-` and `_`), with no padding. */
    fun encodeUrlSafe(bytes: ByteArray): String = encode(bytes, URL_SAFE, pad = false)

    private fun encode(bytes: ByteArray, alphabet: String, pad: Boolean): String {
        val out = StringBuilder((bytes.size + 2) / 3 * 4)
        var i = 0
        while (i < bytes.size) {
            val left = bytes.size - i
            // Up to three bytes as one 24-bit group, its missing bytes zero.
            var group = (bytes[i].toInt() and 0xff) shl 16
            if (left > 1) group = group or ((bytes[i + 1].toInt() and 0xff) shl 8)
            if (left > 2) group = group or (bytes[i + 2].toInt() and 0xff)
            out.append(alphabet[(group shr 18) and 63])
            out.append(alphabet[(group shr 12) and 63])
            if (left > 1) out.append(alphabet[(group shr 6) and 63]) else if (pad) out.append('=')
            if (left > 2) out.append(alphabet[group and 63]) else if (pad) out.append('=')
            i += 3
        }
        return out.toString()
    }
}
