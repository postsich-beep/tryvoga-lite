package io.github.postsichbeep.chutky

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Застосунок щойно оновлено: прибрати завантажений файл і сказати про це. */
class UpdatedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        Updater.apk(context).delete()
        val name = try {
            context.packageManager.getPackageInfo(context.packageName, 0).versionName
        } catch (e: Exception) {
            null
        }
        Updater.notify(
            context,
            "«Відбій» оновлено",
            if (name.isNullOrEmpty()) "Встановлено нову версію." else "Встановлено версію $name.",
        )
        Updater.schedule(context)
    }
}
