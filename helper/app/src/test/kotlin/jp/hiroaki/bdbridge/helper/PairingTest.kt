package jp.hiroaki.bdbridge.helper

import jp.hiroaki.bdbridge.helper.Devices.Companion.CODE_LIFETIME_MS
import jp.hiroaki.bdbridge.helper.Devices.Companion.LOCK_MS
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.Locale

/** Registration by the code on the television's screen, and the tokens it hands out (Devices). */
class PairingTest {
    @get:Rule val folder = TemporaryFolder()

    private val file get() = File(folder.root, "devices.json")
    private val minute = 60 * 1000L

    private fun wrong(code: String) = if (code == "000000") "000001" else "000000"

    private fun register(devices: Devices, now: Long = 0, label: String = "居間の iPhone"): Pairing.Granted =
        devices.redeem(devices.showCode(now)!!, label, now) as Pairing.Granted

    @Test
    fun aCodeIsSixDigitsAndTheSameForTheFiveMinutesItLives() {
        val devices = Devices(file)
        val code = devices.showCode(0)!!
        assertTrue(code, code.length == 6 && code.all { it in '0'..'9' })
        assertEquals(code, devices.showCode(CODE_LIFETIME_MS - 1))
        assertTrue(devices.redeem(code, "a", CODE_LIFETIME_MS - 1) is Pairing.Granted)
    }

    @Test
    fun aCodeIsInAsciiDigitsWhateverTheTelevisionsLanguage() {
        val before = Locale.getDefault()
        // A language whose own digits are not the ASCII ones, which a phone's keyboard may not even have.
        Locale.setDefault(Locale.forLanguageTag("ar-SA-u-nu-arab"))
        try {
            val code = Devices(file).showCode(0)!!
            assertTrue(code, code.length == 6 && code.all { it in '0'..'9' })
        } finally {
            Locale.setDefault(before)
        }
    }

    @Test
    fun anExpiredCodeIsNoCode() {
        val devices = Devices(file)
        val code = devices.showCode(0)!!
        assertSame(Pairing.NoCode, devices.redeem(code, "a", CODE_LIFETIME_MS))
    }

    @Test
    fun noCodeShownOrOneHiddenIsNoCode() {
        val devices = Devices(file)
        assertSame(Pairing.NoCode, devices.redeem("123456", "a", 0))
        val code = devices.showCode(0)!!
        devices.hideCode()
        assertSame(Pairing.NoCode, devices.redeem(code, "a", 0))
    }

    @Test
    fun aRightCodeIsTakenOnce() {
        val devices = Devices(file)
        val code = devices.showCode(0)!!
        assertTrue(devices.redeem(code, "a", 0) is Pairing.Granted)
        assertSame(Pairing.NoCode, devices.redeem(code, "b", 0))
        assertEquals(1, devices.list().size)
    }

    @Test
    fun aWrongCodeIsBadCodeAndLeavesTheCodeAsItWas() {
        val devices = Devices(file)
        val code = devices.showCode(0)!!
        assertSame(Pairing.BadCode, devices.redeem(wrong(code), "a", 0))
        assertEquals(code, devices.showCode(1))
        assertTrue(devices.redeem(code, "a", 1) is Pairing.Granted)
    }

    @Test
    fun theFifthWrongCodeEndsTheCodeAndLocksRegistrationForTenMinutes() {
        val devices = Devices(file)
        val code = devices.showCode(0)!!
        repeat(4) { assertSame(Pairing.BadCode, devices.redeem(wrong(code), "a", 0)) }
        assertSame(Pairing.Locked, devices.redeem(wrong(code), "a", minute))
        // A right code meanwhile is locked out too, and no code is shown.
        assertSame(Pairing.Locked, devices.redeem(code, "a", minute + 1))
        assertNull(devices.showCode(minute + 1))
        assertNull(devices.showCode(minute + LOCK_MS - 1))
        // Once the lock is over, the code it ended is no code, and a new one is shown.
        assertSame(Pairing.NoCode, devices.redeem(code, "a", minute + LOCK_MS))
        val next = devices.showCode(minute + LOCK_MS)!!
        assertTrue(devices.redeem(next, "a", minute + LOCK_MS) is Pairing.Granted)
    }

    @Test
    fun theCountOfWrongCodesStartsAgainAfterARegistration() {
        val devices = Devices(file)
        val first = devices.showCode(0)!!
        repeat(4) { assertSame(Pairing.BadCode, devices.redeem(wrong(first), "a", 0)) }
        assertTrue(devices.redeem(first, "a", 0) is Pairing.Granted)
        val second = devices.showCode(1)!!
        repeat(4) { assertSame(Pairing.BadCode, devices.redeem(wrong(second), "b", 1)) }
        assertSame(Pairing.Locked, devices.redeem(wrong(second), "b", 1))
    }

    @Test
    fun eachRegistrationIsGivenATokenAndAnIdOfItsOwn() {
        val devices = Devices(file)
        val a = register(devices)
        val b = register(devices)
        assertNotEquals(a.token, b.token)
        assertNotEquals(a.device.id, b.device.id)
        // 32 random bytes in URL-safe base64 with no padding, and 8 in hex.
        assertTrue(a.token, a.token.matches(Regex("[A-Za-z0-9_-]{43}")))
        assertTrue(a.device.id, a.device.id.matches(Regex("[0-9a-f]{16}")))
    }

    @Test
    fun onlyTheTokensHashIsInTheFile() {
        val granted = register(Devices(file), now = 5)
        val text = file.readText()
        assertFalse(text.contains(granted.token))
        val kept = JSONObject(text).getJSONArray("devices").getJSONObject(0)
        assertEquals(setOf("id", "label", "createdAt", "lastUsedAt", "tokenHash"), kept.nameSet())
        assertEquals(sha256(granted.token.toByteArray()), kept.getString("tokenHash"))
        assertEquals(granted.device.id, kept.getString("id"))
        assertEquals(5L, kept.getLong("createdAt"))
        assertTrue(kept.isNull("lastUsedAt"))
    }

    @Test
    fun aTokenAuthenticatesItsDeviceAndItsLastUseIsWrittenAtMostOnceAMinute() {
        val devices = Devices(file)
        val granted = register(devices)
        assertEquals(granted.device.id, devices.authenticate(granted.token, 1000)?.id)
        assertEquals(1000L, Devices(file).list().single().lastUsedAt)
        assertNotNull(devices.authenticate(granted.token, 1000 + minute))
        assertEquals(1000L, devices.list().single().lastUsedAt)
        assertEquals(1000L, Devices(file).list().single().lastUsedAt)
        assertNotNull(devices.authenticate(granted.token, 1001 + minute))
        assertEquals(1001L + minute, devices.list().single().lastUsedAt)
        assertEquals(1001L + minute, Devices(file).list().single().lastUsedAt)
    }

    @Test
    fun aTokenNotHandedOutAuthenticatesNothing() {
        val devices = Devices(file)
        val granted = register(devices)
        assertNull(devices.authenticate(granted.token + "x", 0))
        assertNull(devices.authenticate(granted.device.id, 0))
        assertNull(devices.authenticate("", 0))
    }

    @Test
    fun aRevokedDeviceNoLongerAuthenticates() {
        val devices = Devices(file)
        val revoked = register(devices, label = "a")
        val kept = register(devices, label = "b")
        assertTrue(devices.revoke(revoked.device.id))
        assertNull(devices.authenticate(revoked.token, 0))
        assertNotNull(devices.authenticate(kept.token, 0))
        assertFalse(devices.revoke(revoked.device.id))
        assertNull(Devices(file).authenticate(revoked.token, 0))
        assertEquals(listOf(kept.device.id), Devices(file).list().map { it.id })
    }

    @Test
    fun theFileIsReadBackByANewDevices() {
        val devices = Devices(file)
        val a = register(devices, now = 5, label = "a")
        devices.authenticate(a.token, 70_000)
        val b = register(devices, now = 100_000, label = "b")
        val again = Devices(file)
        val listed = again.list()
        assertEquals(listOf(a.device.id, b.device.id), listed.map { it.id })
        assertEquals(listOf("a", "b"), listed.map { it.label })
        assertEquals(listOf(5L, 100_000L), listed.map { it.createdAt })
        assertEquals(listOf(70_000L, null), listed.map { it.lastUsedAt })
        assertEquals(b.device.id, again.authenticate(b.token, 200_000)?.id)
    }

    @Test
    fun aFileThatIsNotJsonGivesNoDevicesAndDoesNotThrow() {
        file.writeText("not json")
        assertTrue(Devices(file).list().isEmpty())
    }

    @Test
    fun aFileWithADeviceThatCannotBeReadGivesNoDevicesAtAll() {
        file.writeText("""{"devices":[{"id":"a","label":"a","tokenHash":"00","createdAt":1,"lastUsedAt":null},{"id":"b"}]}""")
        assertTrue(Devices(file).list().isEmpty())
    }

    @Test
    fun aLabelIsCutTo64CharactersAndABlankOneBecomesTanmatsu() {
        val devices = Devices(file)
        assertEquals("あ".repeat(64), register(devices, label = "あ".repeat(100)).device.label)
        assertEquals("端末", register(devices, label = "   ").device.label)
        assertEquals("端末", register(devices, label = "").device.label)
        assertEquals("端末", Devices(file).list().last().label)
    }

    /** A place the file cannot be renamed into: a folder with something in it. */
    private fun aFolderAt(place: File) {
        place.mkdirs()
        File(place, "inside").writeText("x")
    }

    @Test
    fun aRegistrationWhoseFileCannotBeRenamedIntoPlaceIsGrantedAndIsGoneAtTheNextStart() {
        aFolderAt(file)
        val devices = Devices(file)
        val granted = register(devices)
        assertEquals(granted.device.id, devices.authenticate(granted.token, 1)?.id)
        assertEquals(granted.device.id, devices.takeRegistered()?.id)
        assertTrue(Devices(file).list().isEmpty())
    }

    @Test
    fun aRegistrationWhoseFileCannotBeWrittenThrowsWithTheDeviceKeptUntilTheNextStart() {
        aFolderAt(File(folder.root, "devices.json.tmp"))
        val devices = Devices(file)
        val code = devices.showCode(0)!!
        assertTrue(runCatching { devices.redeem(code, "a", 0) }.exceptionOrNull() is java.io.IOException)
        assertEquals(1, devices.list().size)
        assertEquals("a", devices.takeRegistered()?.label)
        assertSame(Pairing.NoCode, devices.redeem(code, "a", 0))
        assertTrue(Devices(file).list().isEmpty())
    }

    @Test
    fun takeRegisteredHandsTheNewDeviceOverOnce() {
        val devices = Devices(file)
        assertNull(devices.takeRegistered())
        val granted = register(devices)
        assertEquals(granted.device.id, devices.takeRegistered()?.id)
        assertNull(devices.takeRegistered())
    }
}
