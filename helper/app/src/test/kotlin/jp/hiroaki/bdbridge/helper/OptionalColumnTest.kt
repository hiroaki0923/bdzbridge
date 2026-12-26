package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Test

/** The read that names a column not every store has (askWithOptional). */
class OptionalColumnTest {
    private val columns = arrayOf("title", "channel_id")

    /** The columns of each read, in the order they were asked for. */
    private val asked = ArrayList<List<String>>()

    private val with = listOf("title", "channel_id", "event_id")
    private val without = listOf("title", "channel_id")

    @Test
    fun aStoreThatHasTheColumnIsAskedOnceWithItLast() {
        val read = askWithOptional(columns, "event_id") { asked.add(it.toList()); "rows" }
        assertEquals("rows", read.answer)
        assertEquals(true, read.withOptional)
        assertEquals(listOf(with), asked)
    }

    @Test
    fun aStoreThatRefusesTheColumnIsAskedAgainWithoutIt() {
        for (refusal in listOf(IllegalArgumentException("Invalid column event_id"), SecurityException("refused"))) {
            asked.clear()
            val read = askWithOptional(columns, "event_id") {
                asked.add(it.toList())
                if ("event_id" in it) throw refusal
                "rows"
            }
            assertEquals("rows", read.answer)
            assertEquals(false, read.withOptional)
            assertEquals(listOf(with, without), asked)
        }
    }

    @Test
    fun aStoreThatRefusesTheSecondReadTooFailsWithItsAnswerToThat() {
        val second = SecurityException("READ_TV_LISTINGS")
        val thrown = assertThrows(SecurityException::class.java) {
            askWithOptional<String>(columns, "event_id") {
                asked.add(it.toList())
                throw if ("event_id" in it) IllegalArgumentException("Invalid column event_id") else second
            }
        }
        assertSame(second, thrown)
        assertEquals(listOf(with, without), asked)
    }

    /** A store that gives no cursor for the read that names the column may be one that will give it without. */
    @Test
    fun aStoreThatGaveNoAnswerWithTheColumnIsAskedAgainWithoutIt() {
        val read = askWithOptional(columns, "event_id") {
            asked.add(it.toList())
            if ("event_id" in it) throw NoAnswer("program")
            "rows"
        }
        assertEquals("rows", read.answer)
        assertEquals(false, read.withOptional)
        assertEquals(listOf(with, without), asked)
    }

    @Test
    fun aStoreThatGivesNoAnswerEitherWayFailsWithItsSecondSilence() {
        val silences = ArrayList<NoAnswer>()
        val thrown = assertThrows(NoAnswer::class.java) {
            askWithOptional<String>(columns, "event_id") {
                asked.add(it.toList())
                throw NoAnswer("program").also { none -> silences.add(none) }
            }
        }
        assertSame(silences[1], thrown)
        assertEquals(listOf(with, without), asked)
    }

    @Test
    fun withNoOptionalColumnTheReadIsAskedOnceAndItsFailurePassesThrough() {
        val read = askWithOptional(columns, null) { asked.add(it.toList()); "rows" }
        assertEquals(false, read.withOptional)
        assertEquals(listOf(without), asked)
        asked.clear()
        assertThrows(IllegalArgumentException::class.java) {
            askWithOptional<String>(columns, null) { asked.add(it.toList()); throw IllegalArgumentException("title") }
        }
        assertEquals(listOf(without), asked)
    }
}
