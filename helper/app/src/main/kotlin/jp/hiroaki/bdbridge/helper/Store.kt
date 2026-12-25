package jp.hiroaki.bdbridge.helper

/**
 * The TV's guide store as a copy reads it (Snapshots): the tuner's channels, the programmes of those channels and a
 * channel's logo. On the television it is TvGuide's read of the platform's store (TvGuide.store); a test gives rows of
 * its own.
 */
interface Store {
    fun channels(): Read<List<Channel>>

    /**
     * Hands each programme of the given channels to `each`, in the order the store gives them, and gives how many
     * programme rows the store gave in all. One at a time, so that a read of the whole guide is never held twice.
     */
    fun programs(channels: List<Channel>, each: (Program) -> Unit): Int

    /** The channel's logo, or null where it has none or it could not be read. */
    fun logo(channel: Channel): ByteArray?
}

/**
 * What a read of the store gave: what the helper keeps, and how many rows the store gave in all. The store shows an
 * app that holds READ_TV_LISTINGS only its own rows and the rows marked searchable, in each table apart
 * (TvProvider.createSqlParams), so the count tells a store that shows the helper no programmes from programmes it
 * cannot tie to the tuner's channels.
 */
class Read<T>(val kept: T, val rows: Int)

/**
 * The store gave no cursor for a table, as ContentResolver.query does where the provider could not be reached. It is
 * a failure of the read, never a table with no rows: taken for none, it would make a copy with no programmes, or with
 * no channels and so no types at all.
 */
class NoAnswer(table: String) : Exception("the guide store gave no answer for $table")
