package jp.hiroaki.bdbridge.helper

/**
 * When the copies are to be made again (Snapshots): at once where there is none yet, or where another version of the
 * helper made them, which may have read the store otherwise; else once the store has changed and gone quiet for
 * QUIET_MS, or MAX_WAIT_MS after its first change however busy it still is; never while a copy is being made.
 *
 * The changes noted up to the start of a copy are what it takes in (begin). One noted while it reads marks the copies
 * as behind again and is kept when the copy is done, so that a store written to as it was read, the tuner rewriting
 * its programmes, say, is read again once it has gone quiet, not only after its next write. A copy that fails took
 * nothing in, and leaves them as behind as they were, from the first change noted (end), and another version's where
 * they were.
 *
 * Apart from the store and the files, so that it is tested on the computer (FreshnessTest).
 */
class Freshness {
    /** When the store last told of a change: kept with the copies' state, and shown. */
    @Volatile var lastWrite: Long? = null

    @Volatile var building = false
        private set

    /** The first change not yet taken in by a copy, or null when the copies are as new as the store. */
    private var behindSince: Long? = null

    /** Whether another version of the helper made the copies. */
    private var anotherVersions = false

    /** What the copy being made took in as it began: the first change, and whether it replaces another version's. */
    private var takenIn: Long? = null
    private var replacesAnotherVersions = false

    /** The store told of a change. */
    @Synchronized fun noteChange(now: Long) {
        lastWrite = now
        if (behindSince == null) behindSince = now
    }

    /** The copies kept were made by another version of the helper. */
    @Synchronized fun noteAnotherVersion() {
        anotherVersions = true
    }

    @Synchronized fun isDue(now: Long, hasCopy: Boolean): Boolean {
        if (building) return false
        if (!hasCopy || anotherVersions) return true
        val since = behindSince ?: return false
        val last = lastWrite ?: since
        return now - last >= QUIET_MS || now - since >= MAX_WAIT_MS
    }

    /** A copy begins, taking in every change noted so far; false where one is already being made. */
    @Synchronized fun begin(): Boolean {
        if (building) return false
        building = true
        takenIn = behindSince
        behindSince = null
        replacesAnotherVersions = anotherVersions
        anotherVersions = false
        return true
    }

    /** The copy begun is done, or failed (made false). */
    @Synchronized fun end(made: Boolean) {
        building = false
        if (!made) {
            behindSince = listOfNotNull(takenIn, behindSince).minOrNull()
            anotherVersions = replacesAnotherVersions
        }
        takenIn = null
        replacesAnotherVersions = false
    }

    companion object {
        const val QUIET_MS = 10 * 60 * 1000L
        const val MAX_WAIT_MS = 60 * 60 * 1000L
    }
}
