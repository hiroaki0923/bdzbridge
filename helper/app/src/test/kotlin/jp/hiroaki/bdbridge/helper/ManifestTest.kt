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

    /** From Android 14 a foreground service that names no type, or lacks what its type asks for, does not start. */
    @Test
    fun theServiceNamesItsTypeAndTheManifestAsksForWhatTheTypeNeeds() {
        val service = manifest.children("application").single().children("service").single()
        assertEquals(".HelperService", service.named())
        assertEquals("connectedDevice", service.getAttributeNS(android, "foregroundServiceType"))
        val permissions = manifest.children("uses-permission").map { it.named() }
        for (needed in listOf("FOREGROUND_SERVICE", "FOREGROUND_SERVICE_CONNECTED_DEVICE", "CHANGE_NETWORK_STATE")) {
            assertEquals(needed, 1, permissions.count { it == "android.permission.$needed" })
        }
    }
}
