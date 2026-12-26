package jp.hiroaki.bdbridge.helper

/**
 * Finds varints in the protobuf the 2026 tuner puts in `internal_provider_data`, by the numbers of the fields that lead
 * to them: all but the last are messages inside one another, of each the first one there is, and the last is the list.
 * No more of the wire format is read than that needs. What does not read whole gives nothing, never a part of a list.
 * Another tuner's data is not handed to it (Tuner.siblings).
 */
object Protobuf {
    private const val VARINT = 0
    private const val FIXED64 = 1
    private const val LENGTH = 2
    private const val FIXED32 = 5

    /** One field of a message: a varint's value, or the bytes of a field of any other kind, from `from` to `to`. */
    private class Field(val number: Long, val type: Int, val value: Long, val from: Int, val to: Int)

    /**
     * The values of the list at `path`, packed, unpacked or both, in their order. Null where the path is not there or
     * what is on it does not read whole.
     */
    fun varints(bytes: ByteArray, vararg path: Int): List<Long>? {
        val fields = lastMessage(bytes, path) ?: return null
        var values: ArrayList<Long>? = null
        for (field in fields) {
            if (field.number != path.last().toLong() || (field.type != VARINT && field.type != LENGTH)) continue
            val list = values ?: ArrayList<Long>().also { values = it }
            if (field.type == VARINT) {
                list.add(field.value)
                continue
            }
            var at = field.from
            while (at < field.to) {
                val (value, next) = readVarint(bytes, at, field.to) ?: return null
                list.add(value)
                at = next
            }
        }
        return values
    }

    /** Whether a field is at `path`, of whatever kind: what tells a list that is not there from one that does not read. */
    fun has(bytes: ByteArray, vararg path: Int): Boolean =
        lastMessage(bytes, path)?.any { it.number == path.last().toLong() } == true

    /**
     * The fields of the message that holds the last field of `path`, or null where there is none that reads whole. A
     * path of no fields leads nowhere.
     */
    private fun lastMessage(bytes: ByteArray, path: IntArray): List<Field>? {
        if (path.isEmpty()) return null
        var fields = fields(bytes, 0, bytes.size) ?: return null
        for (number in path.dropLast(1)) {
            val message = fields.firstOrNull { it.number == number.toLong() && it.type == LENGTH } ?: return null
            fields = fields(bytes, message.from, message.to) ?: return null
        }
        return fields
    }

    private fun fields(b: ByteArray, from: Int, to: Int): List<Field>? {
        val out = ArrayList<Field>()
        var at = from
        while (at < to) {
            val (tag, afterTag) = readVarint(b, at, to) ?: return null
            val number = tag ushr 3
            if (number == 0L) return null
            val type = (tag and 7).toInt()
            var value = 0L
            var start = afterTag
            val end: Int
            when (type) {
                VARINT -> {
                    val (read, next) = readVarint(b, start, to) ?: return null
                    value = read
                    end = next
                }
                FIXED64, FIXED32 -> {
                    val size = if (type == FIXED64) 8 else 4
                    if (to - start < size) return null
                    end = start + size
                }
                LENGTH -> {
                    val (length, next) = readVarint(b, start, to) ?: return null
                    if (length < 0 || length > to - next) return null
                    start = next
                    end = next + length.toInt()
                }
                else -> return null
            }
            out.add(Field(number, type, value, start, end))
            at = end
        }
        return out
    }

    /** The varint at `at` and where it ends, or null where it does not end before `to` or within ten bytes. */
    private fun readVarint(b: ByteArray, at: Int, to: Int): Pair<Long, Int>? {
        var value = 0L
        for (i in 0 until 10) {
            if (at + i >= to) return null
            val byte = b[at + i].toInt()
            value = value or ((byte and 0x7f).toLong() shl (7 * i))
            if (byte and 0x80 == 0) return value to at + i + 1
        }
        return null
    }
}
