package jp.hiroaki.bdbridge

import android.content.ComponentName
import android.content.pm.PackageManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.work.WorkManager
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * What the app's process sets up as it starts, by the start-up list in the installed manifest
 * (AndroidManifest.xml): WorkManager, which the overnight run is scheduled through, and not emoji2, whose
 * initializer would ask Google Play services' font provider for an emoji font.
 */
@RunWith(AndroidJUnit4::class)
class StartUpTests {
    @Test
    fun theStartSetsUpWorkManagerAndNoEmojiFont() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val provider = ComponentName(context, "androidx.startup.InitializationProvider")
        val list = context.packageManager.getProviderInfo(provider, PackageManager.GET_META_DATA).metaData
        assertTrue("WorkManager is not on the list", list.containsKey("androidx.work.WorkManagerInitializer"))
        assertFalse("emoji2 is on the list", list.containsKey("androidx.emoji2.text.EmojiCompatInitializer"))
        assertTrue("WorkManager was not set up", WorkManager.isInitialized())
    }
}
