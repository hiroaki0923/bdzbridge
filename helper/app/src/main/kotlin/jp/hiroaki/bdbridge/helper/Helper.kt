package jp.hiroaki.bdbridge.helper

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.PowerManager
import android.util.Log
import java.io.File

/** What the service and the screen share: the copies and the registered phones. Made once per process. */
object Helper {
    const val PORT = 8780

    @Volatile private var snapshotsField: Snapshots? = null
    @Volatile private var devicesField: Devices? = null

    fun snapshots(context: Context): Snapshots {
        snapshotsField?.let { return it }
        synchronized(this) {
            snapshotsField?.let { return it }
            val app = context.applicationContext
            return Snapshots(File(app.filesDir, "snapshot"), TvGuide.store(app.contentResolver),
                version = BuildConfig.VERSION_CODE, warn = { Log.w("HelperSnapshots", it) }).also { snapshotsField = it }
        }
    }

    fun devices(context: Context): Devices {
        devicesField?.let { return it }
        synchronized(this) {
            devicesField?.let { return it }
            return Devices(File(context.applicationContext.filesDir, "devices.json"),
                warn = { Log.w("HelperDevices", it) }).also { devicesField = it }
        }
    }

    /** What the routes ask of the television (Api), from the platform, through the given context. */
    fun television(context: Context): Television = object : Television {
        override val helperVersion: String = BuildConfig.VERSION_NAME
        override fun hasListingsPermission() = hasListingsPermission(context)
        override fun tunerInstalled() = tunerInstalled(context)
        override fun now() = System.currentTimeMillis()
    }

    fun hasListingsPermission(context: Context): Boolean =
        context.checkSelfPermission("android.permission.READ_TV_LISTINGS") == PackageManager.PERMISSION_GRANTED

    /** What Low Power Standby leaves the helper while the television is in standby, as far as its Android can say. */
    fun standby(context: Context): StandbyNetwork {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return StandbyNetwork(null, null)
        val power = context.getSystemService(PowerManager::class.java) ?: return StandbyNetwork(null, null)
        val exempt = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) power.isExemptFromLowPowerStandby
            else null
        return StandbyNetwork(power.isLowPowerStandbyEnabled, exempt)
    }

    /** Whether one of the tuners is there. The manifest's queries let the helper see them from Android 11. */
    fun tunerInstalled(context: Context): Boolean = Tuner.PACKAGES.any { name ->
        try {
            context.packageManager.getPackageInfo(name, 0)
            true
        } catch (e: PackageManager.NameNotFoundException) {
            false
        }
    }
}
