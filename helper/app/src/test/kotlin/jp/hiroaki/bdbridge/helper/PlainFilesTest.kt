package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Which of the helper's files are plain Kotlin, tested on the computer, and which are the television's, read from the
 * source. A plain file imports nothing of Android and names nothing of the television's side, whose TvGuide reads the
 * platform's store as it is first touched; what it needs of the platform is handed to it.
 */
class PlainFilesTest {
    private val sources = File("src/main/kotlin/jp/hiroaki/bdbridge/helper")

    private val plain = setOf("Api.kt", "Base64.kt", "Files.kt", "Freshness.kt", "Http.kt", "InputRows.kt", "MsgPack.kt",
        "OptionalColumn.kt", "Pairing.kt", "Protobuf.kt", "Rows.kt", "Snapshots.kt", "StandbyNetwork.kt", "Store.kt", "Tuner.kt")

    private val television = setOf("BootReceiver.kt", "Helper.kt", "HelperService.kt", "InputsSheet.kt", "MainActivity.kt",
        "Screen.kt", "TvGuide.kt", "TvInputs.kt")

    /** A file's code with its comments taken out, so that what they say of Android is not counted. */
    private fun code(name: String): String = File(sources, name).readText()
        .replace(Regex("/\\*.*?\\*/", RegexOption.DOT_MATCHES_ALL), "")
        .replace(Regex("//[^\n]*"), "")

    /**
     * What the television's side declares that another file could name: its classes and objects, and its functions and
     * values that extend nothing (an extension needs the Android type it extends). With the BuildConfig Android writes.
     */
    private val televisionNames: Set<String> by lazy {
        val visible = "^(?:internal |public )?(?:data |sealed |abstract |open |enum )?"
        val declared = Regex("$visible(?:class|object|interface)\\s+(\\w+)|$visible(?:const )?(?:fun|val|var)\\s+(\\w+)(?![\\w.])",
            RegexOption.MULTILINE)
        television.flatMap { name -> declared.findAll(code(name)).map { it.groupValues[1].ifEmpty { it.groupValues[2] } } }
            .toSet() + "BuildConfig"
    }

    @Test
    fun everyFileIsOneOrTheOther() {
        assertTrue(sources.absolutePath, sources.isDirectory)
        val files = sources.list()!!.filter { it.endsWith(".kt") }.toSet()
        assertEquals("a file is listed as neither or as both", plain + television, files)
        assertTrue((plain intersect television).isEmpty())
    }

    @Test
    fun aPlainFileImportsNothingOfAndroid() {
        for (name in plain) {
            val found = Regex("(?<![\\w.])android\\.\\w+").findAll(code(name)).map { it.value }.toList()
            assertEquals(name, emptyList<String>(), found)
        }
    }

    @Test
    fun theTelevisionsNamesAreFound() {
        assertTrue(televisionNames.toString(), televisionNames.containsAll(listOf("Helper", "HelperService", "TvGuide",
            "TunerInput", "typeLabel", "SCREEN_BACKGROUND", "ListSheet")))
        assertTrue(televisionNames.toString(), "inputsSheet" !in televisionNames && "read" !in televisionNames)
    }

    @Test
    fun aPlainFileNamesNothingOfTheTelevisionsSide() {
        for (name in plain) {
            val code = code(name)
            val found = televisionNames.filter { Regex("(?<![\\w.])$it(?!\\w)").containsMatchIn(code) }
            assertEquals(name, emptyList<String>(), found)
        }
    }
}
