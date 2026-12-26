package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException

/** The one way the helper writes a file (writeWhole). */
class FilesTest {
    @get:Rule val folder = TemporaryFolder()

    private val file get() = File(folder.root, "kept.json")

    @Test
    fun aFileIsWrittenWholeWithNothingLeftBesideIt() {
        assertTrue(writeWhole(file, "new".toByteArray()))
        assertEquals("new", file.readText())
        assertEquals(listOf("kept.json"), folder.root.list()!!.toList())
    }

    @Test
    fun aFileThereIsReplaced() {
        file.writeText("old")
        assertTrue(writeWhole(file, "new".toByteArray()))
        assertEquals("new", file.readText())
    }

    @Test
    fun aFileThatCannotBeRenamedIntoPlaceIsFalseWithTheOldOneLeft() {
        file.mkdirs()
        File(file, "inside").writeText("old")
        assertFalse(writeWhole(file, "new".toByteArray()))
        assertEquals("old", File(file, "inside").readText())
    }

    @Test
    fun bytesThatCannotBeWrittenThrowWithTheOldFileLeft() {
        file.writeText("old")
        File(folder.root, "kept.json.tmp").mkdirs()
        File(folder.root, "kept.json.tmp/inside").writeText("x")
        assertTrue(runCatching { writeWhole(file, "new".toByteArray()) }.exceptionOrNull() is IOException)
        assertEquals("old", file.readText())
    }
}
