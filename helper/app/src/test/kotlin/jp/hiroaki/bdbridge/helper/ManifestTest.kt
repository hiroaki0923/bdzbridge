package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertEquals
import org.junit.Test
import org.w3c.dom.Element
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/** What the manifest says that the helper's code goes by, read from the manifest itself. */
class ManifestTest {
    private val android = "http://schemas.android.com/apk/res/android"

    private val manifest: Element = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
        .newDocumentBuilder().parse(File("src/main/AndroidManifest.xml")).documentElement

    private fun Element.children(name: String): List<Element> =
        (0 until childNodes.length).map { childNodes.item(it) }.filterIsInstance<Element>().filter { it.tagName == name }

    private fun Element.named(): String = getAttributeNS(android, "name")

    /** Android 11 and later hide a package not named here, and the helper would say that there is no tuner. */
    @Test
    fun theTunersPackagesAreTheOnesTheHelperAsksToSee() {
        val packages = manifest.children("queries").flatMap { it.children("package") }.map { it.named() }
        assertEquals(Tuner.PACKAGES.sorted(), packages.sorted())
    }
}
