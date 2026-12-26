package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/**
 * That nothing the helper keeps leaves the television in a backup or in a move to another device, read from the
 * manifest and the rules it names. From Android 12 `allowBackup="false"` is sure to hold back only a backup to the
 * cloud, and a move from device to device goes by the rules ("Back up user data with Auto Backup"), which are one
 * file from Android 12 and another before it.
 */
class BackupRulesTest {
    private val android = "http://schemas.android.com/apk/res/android"

    private fun root(path: String): Element =
        DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }.newDocumentBuilder().parse(File(path))
            .documentElement

    private fun Element.children(name: String): List<Element> =
        (0 until childNodes.length).map { childNodes.item(it) }.filterIsInstance<Element>().filter { it.tagName == name }

    /** Every place the rules can name: the app's folders, and the same on the storage open before the first unlock. */
    private val domains = setOf("root", "file", "database", "sharedpref", "external",
        "device_root", "device_file", "device_database", "device_sharedpref")

    @Test
    fun theManifestAllowsNoBackupAndNamesTheRules() {
        val application = root("src/main/AndroidManifest.xml").children("application").single()
        assertEquals("false", application.getAttributeNS(android, "allowBackup"))
        assertEquals("@xml/data_extraction_rules", application.getAttributeNS(android, "dataExtractionRules"))
        assertEquals("@xml/full_backup_content", application.getAttributeNS(android, "fullBackupContent"))
    }

    /** One section of rules leaves everything out: it names nothing to take, and every place whole to leave. */
    private fun assertLeavesEverythingOut(section: String, rule: Element) {
        // One include would turn the section into a list of what is taken.
        assertTrue("$section names nothing to take", rule.children("include").isEmpty())
        val left = rule.children("exclude")
        assertEquals("$section leaves out each place once", domains.size, left.size)
        assertEquals("$section leaves out every place", domains, left.map { it.getAttribute("domain") }.toSet())
        assertTrue("$section leaves out the whole of each place", left.all { it.getAttribute("path") == "." })
    }

    @Test
    fun theRulesLeaveEveryPlaceOutOfABackupAndOutOfAMove() {
        val rules = root("src/main/res/xml/data_extraction_rules.xml")
        assertEquals("data-extraction-rules", rules.tagName)
        for (section in listOf("cloud-backup", "device-transfer")) {
            assertLeavesEverythingOut(section, rules.children(section).single())
        }
    }

    @Test
    fun theRulesOfAndroid11AndOlderLeaveEveryPlaceOutToo() {
        val rules = root("src/main/res/xml/full_backup_content.xml")
        assertEquals("full-backup-content", rules.tagName)
        assertLeavesEverythingOut("full-backup-content", rules)
    }
}
