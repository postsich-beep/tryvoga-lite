package io.github.postsichbeep.chutky

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build

/**
 * Відповідь встановлювача Android на сесію з [Updater.install].
 * Успіх тут не приходить: Android перезапускає застосунок, і повідомлення
 * «оновлено» показує [UpdatedReceiver].
 */
class InstallReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION = "io.github.postsichbeep.chutky.INSTALL_STATUS"
        const val EXTRA_BACKGROUND = "background"
    }

    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirm = if (Build.VERSION.SDK_INT >= 33) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                } ?: return
                confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (intent.getBooleanExtra(EXTRA_BACKGROUND, false)) {
                    // Із фону Android не дасть відкрити вікно: просимо натиснути повідомлення.
                    Updater.notify(
                        context,
                        "Нова версія «Відбій» готова",
                        "Натисніть, щоб встановити оновлення.",
                        confirm,
                    )
                } else {
                    context.startActivity(confirm)
                }
            }
            PackageInstaller.STATUS_SUCCESS -> Unit
            else -> if (intent.getBooleanExtra(EXTRA_BACKGROUND, false)) {
                Updater.notify(
                    context,
                    "Вийшла нова версія «Відбій»",
                    "Натисніть, щоб оновити застосунок.",
                    Updater.updateIntent(context),
                )
            }
        }
    }
}
