package jp.hiroaki.bdbridge.helper

import jp.hiroaki.bdbridge.helper.Devices.Companion.CODE_LIFETIME_MS
import jp.hiroaki.bdbridge.helper.Devices.Companion.LOCK_MS
import jp.hiroaki.bdbridge.helper.Devices.Companion.MAX_FAILURES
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
    /** Where the file's bytes are written before they are renamed into place (writeWhole). */
    private val beside get() = File(folder.root, "devices.json.tmp")
    private val minute = 60 * 1000L
    private val warned = ArrayList<String>()

    /** The registered devices of the file, as the helper reads them as it starts. */
    private fun devices() = Devices(file) { warned.add(it) }

    private fun wrong(code: String) = if (code == "000000") "000001" else "000000"

    private fun register(devices: Devices, now: Long = 0, label: String = "居間の iPhone"): Pairing.Granted =
        devices.redeem(devices.showCode(now)!!, label, now) as Pairing.Granted

    @Test
    fun aCodeIsSixDigitsAndTheSameForTheFiveMinutesItLives() {
        val devices = devices()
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
            val code = devices().showCode(0)!!
            assertTrue(code, code.length == 6 && code.all { it in '0'..'9' })
        } finally {
            Locale.setDefault(before)
        }
    }

    @Test
    fun anExpiredCodeIsNoCode() {
        val devices = devices()
        val code = devices.showCode(0)!!
        assertSame(Pairing.NoCode, devices.redeem(code, "a", CODE_LIFETIME_MS))
    }

    @Test
    fun noCodeShownOrOneHiddenIsNoCode() {
        val devices = devices()
        assertSame(Pairing.NoCode, devices.redeem("123456", "a", 0))
        val code = devices.showCode(0)!!
        devices.hideCode()
        assertSame(Pairing.NoCode, devices.redeem(code, "a", 0))
    }

    @Test
    fun aRightCodeIsTakenOnce() {
        val devices = devices()
        val code = devices.showCode(0)!!
        assertTrue(devices.redeem(code, "a", 0) is Pairing.Granted)
        assertSame(Pairing.NoCode, devices.redeem(code, "b", 0))
        assertEquals(1, devices.list().size)
    }

    @Test
    fun aWrongCodeIsBadCodeAndLeavesTheCodeAsItWas() {
        val devices = devices()
        val code = devices.showCode(0)!!
        assertSame(Pairing.BadCode, devices.redeem(wrong(code), "a", 0))
        assertEquals(code, devices.showCode(1))
        assertTrue(devices.redeem(code, "a", 1) is Pairing.Granted)
    }

    @Test
    fun theFifthWrongCodeEndsTheCodeAndLocksRegistrationForTenMinutes() {
        val devices = devices()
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
        val devices = devices()
        val first = devices.showCode(0)!!
        repeat(4) { assertSame(Pairing.BadCode, devices.redeem(wrong(first), "a", 0)) }
        assertTrue(devices.redeem(first, "a", 0) is Pairing.Granted)
        val second = devices.showCode(1)!!
        repeat(4) { assertSame(Pairing.BadCode, devices.redeem(wrong(second), "b", 1)) }
        assertSame(Pairing.Locked, devices.redeem(wrong(second), "b", 1))
    }

    @Test
    fun eachRegistrationIsGivenATokenAndAnIdOfItsOwn() {
        val devices = devices()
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
        val granted = register(devices(), now = 5)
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
        val devices = devices()
        val granted = register(devices)
        assertEquals(granted.device.id, devices.authenticate(granted.token, 1000)?.id)
        assertEquals(1000L, devices().list().single().lastUsedAt)
        assertNotNull(devices.authenticate(granted.token, 1000 + minute))
        assertEquals(1000L, devices.list().single().lastUsedAt)
        assertEquals(1000L, devices().list().single().lastUsedAt)
        assertNotNull(devices.authenticate(granted.token, 1001 + minute))
        assertEquals(1001L + minute, devices.list().single().lastUsedAt)
        assertEquals(1001L + minute, devices().list().single().lastUsedAt)
    }

    @Test
    fun aLastUseTheFileDoesNotTakeIsWarnedOfWithTheDeviceAuthenticatedAndIsWrittenAgainAMinuteLater() {
        val devices = devices()
        val granted = register(devices)
        aFolderAt(beside)
        assertEquals(granted.device.id, devices.authenticate(granted.token, 1000)?.id)
        assertEquals(1000L, devices.list().single().lastUsedAt)
        assertTrue(warned.toString(), warned.single().startsWith("last use: java.io.FileNotFoundException: "))
        // Kept in memory, so that the file is not tried at every request but a minute later.
        assertNotNull(devices.authenticate(granted.token, 1000 + minute))
        assertEquals(1, warned.size)
        assertNotNull(devices.authenticate(granted.token, 1001 + minute))
        assertEquals(2, warned.size)
        assertNull(devices().list().single().lastUsedAt)
        beside.deleteRecursively()
        assertNotNull(devices.authenticate(granted.token, 1002 + 2 * minute))
        assertEquals(1002L + 2 * minute, devices().list().single().lastUsedAt)
    }

    @Test
    fun aTokenNotHandedOutAuthenticatesNothing() {
        val devices = devices()
        val granted = register(devices)
        assertNull(devices.authenticate(granted.token + "x", 0))
        assertNull(devices.authenticate(granted.device.id, 0))
        assertNull(devices.authenticate("", 0))
    }

    @Test
    fun aRevokedDeviceNoLongerAuthenticates() {
        val devices = devices()
        val revoked = register(devices, label = "a")
        val kept = register(devices, label = "b")
        assertSame(Revocation.Done, devices.revoke(revoked.device.id))
        assertNull(devices.authenticate(revoked.token, 0))
        assertNotNull(devices.authenticate(kept.token, 0))
        assertSame(Revocation.NoSuchDevice, devices.revoke(revoked.device.id))
        assertNull(devices().authenticate(revoked.token, 0))
        assertEquals(listOf(kept.device.id), devices().list().map { it.id })
    }

    @Test
    fun theFileIsReadBackByANewDevices() {
        val devices = devices()
        val a = register(devices, now = 5, label = "a")
        devices.authenticate(a.token, 70_000)
        val b = register(devices, now = 100_000, label = "b")
        val again = devices()
        val listed = again.list()
        assertEquals(listOf(a.device.id, b.device.id), listed.map { it.id })
        assertEquals(listOf("a", "b"), listed.map { it.label })
        assertEquals(listOf(5L, 100_000L), listed.map { it.createdAt })
        assertEquals(listOf(70_000L, null), listed.map { it.lastUsedAt })
        assertEquals(b.device.id, again.authenticate(b.token, 200_000)?.id)
    }

    @Test
    fun aFileThatIsNotJsonGivesNoDevicesAndIsWarnedOf() {
        file.writeText("not json")
        assertTrue(devices().list().isEmpty())
        assertTrue(warned.toString(), warned.single().startsWith("read devices.json: org.json.JSONException: "))
    }

    @Test
    fun noFileYetGivesNoDevicesAndNoWarning() {
        assertTrue(devices().list().isEmpty())
        assertTrue(warned.toString(), warned.isEmpty())
    }

    @Test
    fun aFileWithADeviceThatCannotBeReadGivesNoDevicesAtAll() {
        file.writeText("""{"devices":[{"id":"a","label":"a","tokenHash":"00","createdAt":1,"lastUsedAt":null},{"id":"b"}]}""")
        assertTrue(devices().list().isEmpty())
        assertEquals(1, warned.size)
    }

    @Test
    fun aLabelIsCutTo64CharactersAndABlankOneBecomesTanmatsu() {
        val devices = devices()
        assertEquals("あ".repeat(64), register(devices, label = "あ".repeat(100)).device.label)
        assertEquals("端末", register(devices, label = "   ").device.label)
        assertEquals("端末", register(devices, label = "").device.label)
        assertEquals("端末", devices().list().last().label)
    }

    /**
     * A folder with something in it where a file goes, which nothing can be written or renamed over: at the file,
     * its bytes are written beside it and cannot be renamed into place; beside it, they cannot be written.
     */
    private fun aFolderAt(place: File) {
        place.delete()
        place.mkdirs()
        File(place, "inside").writeText("x")
    }

    /** A registration the file does not take: nothing registered, the code still shown, and the file as it was. */
    private fun aRegistrationNotKeptRegistersNothingAndKeepsTheCode(blocked: File, warning: String) {
        val devices = devices()
        aFolderAt(blocked)
        val code = devices.showCode(0)!!
        assertSame(Pairing.NotKept, devices.redeem(code, "a", minute))
        assertTrue(devices.list().isEmpty())
        assertNull(devices.takeRegistered())
        assertEquals(code, devices.showCode(minute))
        assertTrue(warned.toString(), warned.single().startsWith(warning))
        assertTrue(devices().list().isEmpty())
    }

    @Test
    fun aRegistrationWhoseFileCannotBeRenamedIntoPlaceIsNotKeptAndTheCodeStays() =
        aRegistrationNotKeptRegistersNothingAndKeepsTheCode(file, "register: rename devices.json.tmp")

    @Test
    fun aRegistrationWhoseFileCannotBeWrittenIsNotKeptAndTheCodeStays() =
        aRegistrationNotKeptRegistersNothingAndKeepsTheCode(beside, "register: java.io.FileNotFoundException: ")

    @Test
    fun theCodeOfARegistrationNotKeptIsGrantedOnceTheFileCanBeWritten() {
        aFolderAt(beside)
        val devices = devices()
        val code = devices.showCode(0)!!
        assertSame(Pairing.NotKept, devices.redeem(code, "a", minute))
        beside.deleteRecursively()
        val granted = devices.redeem(code, "a", 2 * minute) as Pairing.Granted
        assertEquals(granted.device.id, devices.takeRegistered()?.id)
        assertSame(Pairing.NoCode, devices.redeem(code, "b", 2 * minute))
        assertEquals(granted.device.id, devices().authenticate(granted.token, 3 * minute)?.id)
    }

    @Test
    fun theCodeOfARegistrationNotKeptEndsWhenItWouldHaveEnded() {
        aFolderAt(beside)
        val devices = devices()
        val code = devices.showCode(0)!!
        assertSame(Pairing.NotKept, devices.redeem(code, "a", minute))
        beside.deleteRecursively()
        assertSame(Pairing.NoCode, devices.redeem(code, "a", CODE_LIFETIME_MS))
    }

    @Test
    fun registrationsNotKeptAreNotCountedTowardsTheLock() {
        aFolderAt(beside)
        val devices = devices()
        val code = devices.showCode(0)!!
        repeat(MAX_FAILURES + 1) { assertSame(Pairing.NotKept, devices.redeem(code, "a", 0)) }
        assertSame(Pairing.BadCode, devices.redeem(wrong(code), "a", 0))
        assertEquals(code, devices.showCode(0))
    }

    @Test
    fun aRegistrationNotKeptLeavesTheCountOfWrongCodesAsItWas() {
        aFolderAt(beside)
        val devices = devices()
        val code = devices.showCode(0)!!
        repeat(MAX_FAILURES - 1) { assertSame(Pairing.BadCode, devices.redeem(wrong(code), "a", 0)) }
        assertSame(Pairing.NotKept, devices.redeem(code, "a", 0))
        assertSame(Pairing.Locked, devices.redeem(wrong(code), "a", 0))
    }

    /** A revoke the file does not take: the device still listed where it was, and its token still good. */
    private fun aRevokeNotKeptLeavesTheDeviceRegistered(blocked: File, warning: String) {
        val devices = devices()
        val revoked = register(devices, label = "a")
        val other = register(devices, label = "b")
        // Its last use written while the file can be, so that the device asked for below writes nothing.
        devices.authenticate(revoked.token, 0)
        aFolderAt(blocked)
        assertSame(Revocation.NotKept, devices.revoke(revoked.device.id))
        assertEquals(listOf(revoked.device.id, other.device.id), devices.list().map { it.id })
        assertEquals(revoked.device.id, devices.authenticate(revoked.token, 1)?.id)
        assertTrue(warned.toString(), warned.single().startsWith(warning))
    }

    @Test
    fun aRevokeWhoseFileCannotBeRenamedIntoPlaceIsNotKeptAndTheDeviceStaysRegistered() =
        aRevokeNotKeptLeavesTheDeviceRegistered(file, "revoke: rename devices.json.tmp")

    @Test
    fun aRevokeWhoseFileCannotBeWrittenIsNotKeptAndTheDeviceStaysRegistered() =
        aRevokeNotKeptLeavesTheDeviceRegistered(beside, "revoke: java.io.FileNotFoundException: ")

    @Test
    fun aRevokeNotKeptIsDoneWhenAskedAgainOnceTheFileCanBeWritten() {
        val devices = devices()
        val revoked = register(devices)
        devices.authenticate(revoked.token, 0)
        aFolderAt(beside)
        assertSame(Revocation.NotKept, devices.revoke(revoked.device.id))
        // The file as it was: the next start has the device too.
        assertEquals(revoked.device.id, devices().authenticate(revoked.token, 1)?.id)
        beside.deleteRecursively()
        assertSame(Revocation.Done, devices.revoke(revoked.device.id))
        assertTrue(devices.list().isEmpty())
        assertNull(devices().authenticate(revoked.token, 0))
    }

    @Test
    fun takeRegisteredHandsTheNewDeviceOverOnce() {
        val devices = devices()
        assertNull(devices.takeRegistered())
        val granted = register(devices)
        assertEquals(granted.device.id, devices.takeRegistered()?.id)
        assertNull(devices.takeRegistered())
    }
}
