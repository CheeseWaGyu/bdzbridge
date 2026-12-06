package jp.hiroaki.bdbridge

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The system's permissions the installed app asks for, which docs/privacy.md lists one by one: the LAN and the
 * network's state, and the two WorkManager brings for the overnight run. Not WorkManager's FOREGROUND_SERVICE, which
 * the manifest takes out, since the overnight run is never a foreground service (AndroidManifest.xml).
 */
@RunWith(AndroidJUnit4::class)
class PermissionsTests {
    @Test
    fun theAppAsksForThePermissionsThePolicyLists() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val manager = context.packageManager
        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            manager.getPackageInfo(context.packageName,
                                   PackageManager.PackageInfoFlags.of(PackageManager.GET_PERMISSIONS.toLong()))
        } else {
            @Suppress("DEPRECATION")
            manager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS)
        }
        val asked = info.requestedPermissions.orEmpty().filter { it.startsWith("android.permission.") }.toSet()
        assertEquals(setOf(Manifest.permission.INTERNET, Manifest.permission.ACCESS_NETWORK_STATE,
                           Manifest.permission.RECEIVE_BOOT_COMPLETED, Manifest.permission.WAKE_LOCK),
                     asked)
    }
}
