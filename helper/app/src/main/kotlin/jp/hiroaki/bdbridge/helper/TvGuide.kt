package jp.hiroaki.bdbridge.helper

import android.content.ContentResolver
import android.database.Cursor
import android.net.Uri

private fun ContentResolver.read(uri: Uri, projection: Array<String>): Cursor =
    query(uri, projection, null, null, null) ?: throw NoAnswer(uri.lastPathSegment ?: uri.toString())

private fun Cursor.intOrNull(column: Int): Int? = if (isNull(column)) null else getInt(column)

private fun Cursor.longOrNull(column: Int): Long? = if (isNull(column)) null else getLong(column)

/**
 * Reads the Sony tuner's rows from Android's TV guide store (`content://android.media.tv`).
 * The store refuses a WHERE clause from a caller with only READ_TV_LISTINGS, so everything is read and
 * narrowed here. Only channels, programmes and logos are read; never what was watched or recommended. What the
 * rows mean, apart from the store, is Tuner's, and the JSON they are served as is theirs (Channel, Program).
 */
object TvGuide {
    private val CHANNELS = Uri.parse("content://android.media.tv/channel")
    private val PROGRAMS = Uri.parse("content://android.media.tv/program")

    /**
     * Counts what the store shows of each TV input (InputRows), as the screen's list of inputs opens. It reads only
     * the columns it counts by, a channel's input and network ID and a programme's channel, so that it is done in
     * moments where a copy's read of every column takes minutes.
     */
    fun countByInput(cr: ContentResolver): Map<String, InputRows> {
        val tally = InputTally()
        cr.read(CHANNELS, arrayOf("_id", "input_id", "original_network_id")).use { c ->
            while (c.moveToNext()) tally.channel(c.getLong(0), c.getString(1) ?: "", if (c.isNull(2)) null else c.getInt(2))
        }
        cr.read(PROGRAMS, arrayOf("channel_id")).use { c ->
            while (c.moveToNext()) if (!c.isNull(0)) tally.program(c.getLong(0))
        }
        return tally.rows()
    }

    /** The store a copy reads (Snapshots), over the given resolver. */
    fun store(cr: ContentResolver): Store = object : Store {
        override fun channels() = TvGuide.channels(cr)
        override fun programs(channels: List<Channel>, each: (Program) -> Unit) = TvGuide.programs(cr, channels, each)
        override fun logo(channel: Channel) = TvGuide.logo(cr, channel.id)
    }

    fun channels(cr: ContentResolver): Read<List<Channel>> {
        val out = ArrayList<Channel>()
        var rows = 0
        val projection = arrayOf("_id", "package_name", "input_id", "display_number", "display_name",
            "original_network_id", "transport_stream_id", "service_id", "service_type", "browsable", "internal_provider_data")
        cr.read(CHANNELS, projection).use { c ->
            while (c.moveToNext()) {
                rows++
                if (c.getString(1) != Tuner.PACKAGE) continue
                val bt = Tuner.typeOf(c.getString(2)) ?: continue
                out.add(Channel(
                    id = c.getLong(0), bt = bt,
                    sid = c.getInt(7), onid = c.getInt(5), tsid = c.getInt(6),
                    number = c.getString(3), name = c.getString(4), serviceType = c.getString(8),
                    browsable = c.getInt(9) != 0,
                    data = if (c.isNull(10)) null else c.getBlob(10),
                ))
            }
        }
        return Read(out, rows)
    }

    /** Hands each programme of the given channels to `each`; gives how many programme rows the store gave in all. */
    fun programs(cr: ContentResolver, channels: List<Channel>, each: (Program) -> Unit): Int {
        val byId = channels.associateBy { it.id }
        var rows = 0
        val projection = arrayOf("channel_id", "title", "start_time_utc_millis", "end_time_utc_millis",
            "short_description", "long_description", "broadcast_genre", "canonical_genre", "content_rating",
            "video_width", "video_height", "internal_provider_flag1", "internal_provider_flag2",
            "internal_provider_flag3", "internal_provider_flag4", "internal_provider_data", "recording_prohibited")
        cr.read(PROGRAMS, projection).use { c ->
            while (c.moveToNext()) {
                rows++
                val channel = byId[c.getLong(0)] ?: continue
                each(Program(
                    channel = channel,
                    title = c.getString(1),
                    startMs = c.getLong(2), endMs = c.getLong(3),
                    short = c.getString(4), long = c.getString(5),
                    genre = c.getString(6), canonicalGenre = c.getString(7), rating = c.getString(8),
                    videoWidth = c.intOrNull(9), videoHeight = c.intOrNull(10),
                    flag1 = c.longOrNull(11), flag2 = c.longOrNull(12), flag3 = c.longOrNull(13), flag4 = c.longOrNull(14),
                    data = if (c.isNull(15)) null else c.getBlob(15),
                    recordingProhibited = c.intOrNull(16),
                ))
            }
        }
        return rows
    }

    fun logo(cr: ContentResolver, channelId: Long): ByteArray? = try {
        cr.openInputStream(Uri.parse("content://android.media.tv/channel/$channelId/logo"))?.use { it.readBytes() }
    } catch (e: Exception) {
        null
    }
}
