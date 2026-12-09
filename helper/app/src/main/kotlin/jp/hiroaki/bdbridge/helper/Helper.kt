package jp.hiroaki.bdbridge.helper

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.PowerManager
import java.io.File

/** What the service and the screen share: the copies and the registered phones. Made once per process. */
object Helper {
    const val PORT = 8780
    const val API_VERSION = 1

    @Volatile private var snapshotsField: Snapshots? = null
    @Volatile private var devicesField: Devices? = null
    @Volatile var startedAt: Long? = null

    fun snapshots(context: Context): Snapshots {
        snapshotsField?.let { return it }
        synchronized(this) {
            snapshotsField?.let { return it }
            val app = context.applicationContext
            return Snapshots(File(app.filesDir, "snapshot"), app.contentResolver).also { snapshotsField = it }
        }
    }

    fun devices(context: Context): Devices {
        devicesField?.let { return it }
        synchronized(this) {
            devicesField?.let { return it }
            return Devices(File(context.applicationContext.filesDir, "devices.json")).also { devicesField = it }
        }
    }

    fun hasListingsPermission(context: Context): Boolean =
        context.checkSelfPermission("android.permission.READ_TV_LISTINGS") == PackageManager.PERMISSION_GRANTED

    fun tunerInstalled(context: Context): Boolean = Tuner.PACKAGES.any { name ->
        try {
            context.packageManager.getPackageInfo(name, 0)
            true
        } catch (e: PackageManager.NameNotFoundException) {
            false
        }
    }

    /**
     * Whether the helper can answer while the television is in standby, as far as Android's Low Power Standby
     * (Android 13) says: on a set that has it on, only the apps of its policy keep the network once the set is
     * asleep, and the helper is not one of them (seen on the K-55XR70M2, docs/xr70m2.md). It is turned off with
     * `adb shell settings put global low_power_standby_enabled 0`, which a software update may put back.
     */
    fun standby(context: Context): StandbyNetwork {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return StandbyNetwork(null, null)
        val power = context.getSystemService(PowerManager::class.java) ?: return StandbyNetwork(null, null)
        val exempt = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) power.isExemptFromLowPowerStandby else null
        return StandbyNetwork(power.isLowPowerStandbyEnabled, exempt)
    }
}

/**
 * What Low Power Standby leaves the helper: [enabled] is null before Android 13, which has none, and [exempt] before
 * Android 14, which cannot say. [reachable] is false only where it is on and the helper is not exempt from it, null
 * where it is on and the set cannot say, true otherwise. Apart from the platform, so that it is tested on the computer.
 */
class StandbyNetwork(val enabled: Boolean?, val exempt: Boolean?) {
    val reachable: Boolean? get() = when {
        enabled != true -> true
        exempt == true -> true
        exempt == false -> false
        else -> null
    }
}
