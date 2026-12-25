package jp.hiroaki.bdbridge.helper

import android.content.Context
import android.content.pm.PackageManager
import android.os.SystemClock
import android.util.Log
import java.io.File
import java.util.TimeZone

/** What the service and the screen share: the copies and the registered phones. Made once per process. */
object Helper {
    const val PORT = 8780

    @Volatile private var snapshotsField: Snapshots? = null
    @Volatile private var devicesField: Devices? = null
    @Volatile var startedAt: Long? = null

    fun snapshots(context: Context): Snapshots {
        snapshotsField?.let { return it }
        synchronized(this) {
            snapshotsField?.let { return it }
            val app = context.applicationContext
            return Snapshots(File(app.filesDir, "snapshot"), TvGuide.store(app.contentResolver),
                warn = { Log.w("HelperSnapshots", it) }).also { snapshotsField = it }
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
        override fun timeZone(): String = TimeZone.getDefault().id
        override fun bootedAt() = System.currentTimeMillis() - SystemClock.elapsedRealtime()
        override fun startedAt() = startedAt
        override fun freeSpace() = context.filesDir.usableSpace
    }

    fun hasListingsPermission(context: Context): Boolean =
        context.checkSelfPermission("android.permission.READ_TV_LISTINGS") == PackageManager.PERMISSION_GRANTED

    fun tunerInstalled(context: Context): Boolean = try {
        context.packageManager.getPackageInfo(Tuner.PACKAGE, 0)
        true
    } catch (e: PackageManager.NameNotFoundException) {
        false
    }
}
