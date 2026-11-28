package io.github.postsichbeep.chutky

import android.app.job.JobParameters
import android.app.job.JobService

/**
 * Фонова перевірка оновлень, навіть коли застосунок закрито.
 * - Нової версії немає — нічого не відбувається.
 * - Є, і мережа без ліміту (Wi-Fi) — завантажити й встановити; на Android 12+
 *   без вікна підтвердження, далі прийде повідомлення «оновлено».
 * - Є, але мобільний інтернет — лише повідомлення: 36 МБ без згоди не завантажуємо.
 */
class UpdateJob : JobService() {
    @Volatile private var worker: Thread? = null

    override fun onStartJob(params: JobParameters): Boolean {
        worker = Thread {
            try {
                run()
            } catch (e: Exception) {
                // Немає зв'язку чи місця: наступна перевірка за розкладом.
            } finally {
                jobFinished(params, false)
            }
        }.apply { start() }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        worker?.interrupt()
        return true
    }

    private fun run() {
        val context = applicationContext
        val (code, name) = Updater.latest() ?: return
        val installed = Updater.installedCode(context)
        if (code <= installed) return
        val version = name ?: code.toString()
        if (!Updater.unmetered(context) || !Updater.mayInstall(context)) {
            Updater.notify(
                context,
                "Вийшла нова версія «Відбій»",
                "Версія $version. Натисніть, щоб оновити.",
                Updater.updateIntent(context),
            )
            return
        }
        if (Updater.downloadedCode(context) < code) {
            Updater.download(context)
        }
        if (Updater.downloadedCode(context) <= installed) return
        Updater.install(context, fromBackground = true)
    }
}
