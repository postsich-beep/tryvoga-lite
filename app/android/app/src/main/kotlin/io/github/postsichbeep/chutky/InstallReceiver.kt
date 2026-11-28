package io.github.postsichbeep.chutky

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build

/**
 * Відповідь встановлювача Android на сесію з [Updater.install].
 * Успіх тут зазвичай не обробляється: Android перезапускає застосунок, і повідомлення
 * «оновлено» показує [UpdatedReceiver]. Відкритий застосунок дізнається про результат
 * через [Updater.emit] і показує причину у вікні оновлення.
 */
class InstallReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION = "io.github.postsichbeep.chutky.INSTALL_STATUS"
        const val EXTRA_BACKGROUND = "background"
        const val EXTRA_CODE = "code"
    }

    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        val background = intent.getBooleanExtra(EXTRA_BACKGROUND, false)
        val code = intent.getLongExtra(EXTRA_CODE, -1)
        if (status != PackageInstaller.STATUS_SUCCESS) Updater.installFinished()
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> pending(context, intent)
            PackageInstaller.STATUS_SUCCESS -> Unit
            // Скасував сам користувач у вікні Android: без повідомлень і без лічильника невдач.
            PackageInstaller.STATUS_FAILURE_ABORTED -> Updater.emit("failed:aborted")
            else -> failed(context, status, background, code)
        }
    }

    private fun pending(context: Context, intent: Intent) {
        val confirm = if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
        } ?: return
        confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        // Просили без вікна, а Android чи оболонка виробника все одно питає: надалі на цьому
        // пристрої (до оновлення Android) вікно показується одразу, а не після згортання.
        if (Build.VERSION.SDK_INT >= 31) Updater.markSilentRefused(context)
        if (Updater.visible > 0) {
            try {
                context.startActivity(confirm)
                Updater.emit("pending")
                return
            } catch (e: Exception) {
                // Android не дав відкрити вікно (обмеження запуску з фону): нижче — повідомлення.
            }
        }
        Updater.emit("failed:pending")
        Updater.notify(
            context,
            "Нова версія «Відбій» готова",
            "Натисніть, щоб встановити оновлення.",
            confirm,
        )
    }

    private fun failed(context: Context, status: Int, background: Boolean, code: Long) {
        val reason = when (status) {
            PackageInstaller.STATUS_FAILURE_CONFLICT -> "conflict"
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> "incompatible"
            PackageInstaller.STATUS_FAILURE_STORAGE -> "storage"
            PackageInstaller.STATUS_FAILURE_BLOCKED -> "blocked"
            PackageInstaller.STATUS_FAILURE_INVALID -> "invalid"
            else -> "other"
        }
        // Файл, який Android відкинув, удруге не підійде: без цього кожна наступна спроба
        // впиралася б у той самий файл (він «новіший», тож заново не завантажується).
        if (reason == "invalid" || reason == "conflict" || reason == "incompatible") {
            Updater.apk(context).delete()
        }
        if (code > 0) Updater.recordFailure(context, code)
        // Незрозуміла відмова сесії, а застосунок на екрані: системне вікно, як до збірки 29.
        if (reason == "other" && !background && Updater.visible > 0 && Updater.legacyInstall(context)) {
            Updater.emit("pending")
            return
        }
        Updater.emit("failed:$reason")
        if (!background || Updater.visible > 0) return
        val text = when (reason) {
            "conflict" -> "Нова версія підписана іншим ключем. Відкрийте застосунок, щоб дізнатися, що робити."
            "storage" -> "Замало місця на телефоні. Звільніть близько 150 МБ — оновлення спробує ще раз."
            "blocked" -> "Android заблокував встановлення. Відкрийте застосунок, щоб оновити вручну."
            else -> "Натисніть, щоб оновити застосунок."
        }
        Updater.notifyOnce(
            context,
            "failed:$code:$reason",
            "Оновлення «Відбій» не встановилося",
            text,
            Updater.updateIntent(context),
        )
    }
}
