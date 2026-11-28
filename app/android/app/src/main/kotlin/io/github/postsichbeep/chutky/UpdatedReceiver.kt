package io.github.postsichbeep.chutky

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Застосунок щойно оновлено: прибрати файли, тихо сказати, що нового, і відновити розклад. */
class UpdatedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        val code = try {
            Updater.installedCode(context)
        } catch (e: Exception) {
            -1L
        }
        val notes = Updater.rememberedNotes(context, code)
        Updater.cleanup(context)
        val name = try {
            context.packageManager.getPackageInfo(context.packageName, 0).versionName
        } catch (e: Exception) {
            null
        }
        val text = buildString {
            append(if (name.isNullOrEmpty()) "Встановлено нову версію." else "Встановлено версію $name.")
            if (notes != null) append("\n").append(notes)
        }
        Updater.notify(context, "«Відбій» оновлено", text)
        Updater.schedule(context)
    }
}
