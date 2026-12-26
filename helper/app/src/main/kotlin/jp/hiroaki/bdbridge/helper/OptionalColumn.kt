package jp.hiroaki.bdbridge.helper

/** What a read that named an optional column was answered with, and whether it was the read that named it. */
class Asked<T>(val answer: T, val withOptional: Boolean)

/**
 * Asks for the columns with one more that not every store has, or without it where `optional` is null. A store that
 * refuses the read that names it, or gives no answer to it (NoAnswer), is asked again without it, so that a column the
 * helper can do without never stops a copy being made. What the second read comes to stands: its answer, its failure
 * or its silence. `ask` only gets the answer and reads nothing of it: rows handed on before a second read would come
 * twice.
 *
 * Apart from the store, so that it is tested on the computer (OptionalColumnTest).
 */
fun <T> askWithOptional(columns: Array<String>, optional: String?, ask: (Array<String>) -> T): Asked<T> {
    if (optional != null) {
        try {
            return Asked(ask(columns + optional), withOptional = true)
        } catch (e: Exception) {
            // Refused, or not answered, with it: asked without it below.
        }
    }
    return Asked(ask(columns), withOptional = false)
}
