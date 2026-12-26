package jp.hiroaki.bdbridge.helper

import org.json.JSONArray
import org.json.JSONObject

/**
 * One of the tuner's channels, as the TV's guide store has it. Nothing is normalised. `packageName` is the package that
 * wrote its row, which says how its programmes' data is read (Tuner.siblingsInData); it is not served.
 */
class Channel(
    val id: Long,
    val packageName: String,
    val bt: String,
    val sid: Int,
    val onid: Int,
    val tsid: Int,
    val number: String?,
    val name: String?,
    val browsable: Boolean,
) {
    /** The channel as /v1/channels serves it: what the store has, a column it has none in as null. */
    fun toJson(hasPrograms: Boolean): JSONObject = JSONObject().put("bt", bt).put("sid", sid).put("onid", onid)
        .put("tsid", tsid).put("number", number ?: JSONObject.NULL).put("name", name ?: JSONObject.NULL)
        .put("browsable", browsable).put("hasPrograms", hasPrograms)
}

/**
 * One programme of a channel the helper keeps, as the TV's guide store has it, its columns by their own names.
 * Nothing is normalised.
 */
class Program(
    val channel: Channel,
    val title: String?,
    val startMs: Long,
    val endMs: Long,
    val short: String?,
    val long: String?,
    val genre: String?,
    val rating: String?,
    val flag2: Long?,
    val flag3: Long?,
    val eventId: Long?,
    val data: ByteArray?,
) {
    /**
     * The row the guide serves. The text columns are there as null where the store has none, the numbers only where it
     * has them. The tuner's event ID is served as `eid`: internal_provider_flag3, where the X95K's tuner keeps it, or
     * where that is empty the store's own event_id, where the 2026 tuner does and whose 0 is none. A long description
     * that begins with the short one and a blank line gives only the rest, as `longTail`. The sibling services are
     * read from the tuner's data where it holds them (Tuner.siblingsInData); the data is not served itself.
     */
    fun toJson(): JSONObject {
        val row = JSONObject()
        row.put("sid", channel.sid)
        val eid = flag3 ?: eventId?.takeIf { it > 0 }
        if (eid != null) row.put("eid", eid)
        row.put("startMs", startMs)
        row.put("endMs", endMs)
        row.put("title", title ?: JSONObject.NULL)
        row.put("short", short ?: JSONObject.NULL)
        if (long != null) {
            if (short != null && short.isNotEmpty() && long.startsWith(short + "\n\n")) {
                row.put("longTail", long.substring(short.length + 2))
            } else {
                row.put("long", long)
            }
        }
        row.put("genre", genre ?: JSONObject.NULL)
        row.put("rating", rating ?: JSONObject.NULL)
        if (flag2 != null) row.put("flag2", flag2)
        if (data != null && Tuner.siblingsInData(channel.packageName)) {
            val arrays = MsgPack.decode(data).filterIsInstance<List<*>>()
            if (arrays.isNotEmpty()) row.put("siblings", JSONArray(arrays[0]))
        }
        return row
    }
}
