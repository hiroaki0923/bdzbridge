package jp.hiroaki.bdbridge.helper

import org.json.JSONArray
import org.json.JSONObject

/** One of the tuner's channels, as the TV's guide store has it. Nothing is normalised. */
class Channel(
    val id: Long,
    val bt: String,
    val sid: Int,
    val onid: Int,
    val tsid: Int,
    val number: String?,
    val name: String?,
    val serviceType: String?,
    val browsable: Boolean,
    val data: ByteArray?,
) {
    /**
     * The channel as /v1/channels serves it: what the store has, a column it has none in as null, and the tuner's data
     * in base64 with the sibling services read from it, where it has any.
     */
    fun toJson(hasPrograms: Boolean): JSONObject {
        val o = JSONObject().put("bt", bt).put("sid", sid).put("onid", onid).put("tsid", tsid)
            .put("number", number ?: JSONObject.NULL).put("name", name ?: JSONObject.NULL)
            .put("serviceType", serviceType ?: JSONObject.NULL).put("browsable", browsable)
            .put("hasPrograms", hasPrograms)
        if (data != null) {
            o.put("data", Base64.encode(data))
            val arrays = MsgPack.decode(data).filterIsInstance<List<*>>()
            if (arrays.isNotEmpty()) o.put("siblings", JSONArray(arrays[0]))
        }
        return o
    }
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
    val canonicalGenre: String?,
    val rating: String?,
    val videoWidth: Int?,
    val videoHeight: Int?,
    val flag1: Long?,
    val flag2: Long?,
    val flag3: Long?,
    val flag4: Long?,
    val data: ByteArray?,
    val recordingProhibited: Int?,
) {
    /**
     * The row the guide serves. The text columns are there as null where the store has none, the numbers only where it
     * has them. The tuner's event ID is internal_provider_flag3, served as `eid`. A long description that begins with
     * the short one and a blank line gives only the rest, as `longTail`. The tuner's data is given in base64, with the
     * sibling services and their event IDs read from it.
     */
    fun toJson(): JSONObject {
        val row = JSONObject()
        row.put("sid", channel.sid)
        if (flag3 != null) row.put("eid", flag3)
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
        row.put("canonicalGenre", canonicalGenre ?: JSONObject.NULL)
        row.put("rating", rating ?: JSONObject.NULL)
        if (videoWidth != null) row.put("videoWidth", videoWidth)
        if (videoHeight != null) row.put("videoHeight", videoHeight)
        if (flag1 != null) row.put("flag1", flag1)
        if (flag2 != null) row.put("flag2", flag2)
        if (flag4 != null) row.put("flag4", flag4)
        if (recordingProhibited != null) row.put("recordingProhibited", recordingProhibited)
        if (data != null) {
            row.put("data", Base64.encode(data))
            val arrays = MsgPack.decode(data).filterIsInstance<List<*>>()
            if (arrays.isNotEmpty()) row.put("siblings", JSONArray(arrays[0]))
            if (arrays.size >= 2) row.put("siblingEids", JSONArray(arrays[1]))
        }
        return row
    }
}
