package jp.hiroaki.bdbridge.helper

import android.content.Context
import android.content.pm.ApplicationInfo
import android.media.tv.TvInputInfo
import android.media.tv.TvInputManager

/** One of the television's inputs of the tuner's kind, as the platform lists it. */
class TunerInput(val id: String, val packageName: String, val preinstalled: Boolean)

object TvInputs {
    /**
     * The television's inputs of the tuner's kind, or null where the platform has no TV input service or would not
     * list them. Listing them needs no permission (TvInputManagerService.getTvInputList, Android 7 to 12). The kind
     * is the platform's own for any input that is neither HDMI nor other hardware, so an app that writes channels of
     * its own is among them as well as the broadcast tuners. HDMI and the other hardware inputs write no guide and
     * are left out.
     */
    fun tuners(context: Context): List<TunerInput>? = try {
        (context.getSystemService(Context.TV_INPUT_SERVICE) as? TvInputManager)?.tvInputList
            ?.filter { it.type == TvInputInfo.TYPE_TUNER }
            ?.map {
                val service = it.serviceInfo
                val system = ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP
                TunerInput(it.id, service.packageName, (service.applicationInfo.flags and system) != 0)
            }
    } catch (e: RuntimeException) {
        null
    }
}
