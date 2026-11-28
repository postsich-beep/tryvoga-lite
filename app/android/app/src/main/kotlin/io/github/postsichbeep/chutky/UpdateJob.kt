package io.github.postsichbeep.chutky

import android.app.job.JobParameters
import android.app.job.JobService
import android.content.Context
import android.os.Build
import java.util.concurrent.ConcurrentHashMap

/**
 * Фонова перевірка оновлень, навіть коли застосунок закрито.
 * - Нової версії немає — нічого не відбувається.
 * - Є, мережа без ліміту (Wi-Fi) і дозвіл на встановлення — завантажити й звірити;
 *   на Android 12+ встановити без вікна, але лише коли застосунок не на екрані
 *   (згорнутий 15 хв або екран вимкнено). Далі — тихе повідомлення «Оновлено».
 * - Є, але мобільний інтернет, немає дозволу, Android 7–11 чи аварійний вимикач
 *   у version.json — одне тихе повідомлення на добу; натиск відкриває застосунок.
 * Завдання не залежить від Flutter: навіть якщо інтерфейс нової збірки зламано,
 * фон поставить виправлену.
 */
class UpdateJob : JobService() {
    private val workers = ConcurrentHashMap<Int, Thread>()
    private val cancelled: MutableSet<Int> = ConcurrentHashMap.newKeySet()

    override fun onStartJob(params: JobParameters): Boolean {
        val id = params.jobId
        cancelled.remove(id)
        val worker = Thread {
            try {
                if (id == Updater.RETRY_JOB_ID) retry() else checkForUpdate(params)
            } catch (e: Exception) {
                // Немає зв'язку чи місця: наступна перевірка за розкладом.
            } finally {
                workers.remove(id)
                if (!cancelled.remove(id)) jobFinished(params, false)
            }
        }
        workers[id] = worker
        worker.start()
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        cancelled.add(params.jobId)
        workers[params.jobId]?.interrupt()
        return true
    }

    private fun checkForUpdate(params: JobParameters) {
        val context = applicationContext
        val release = Updater.latest() ?: return
        val installed = Updater.installedCode(context)
        if (release.code <= installed) return
        Updater.remember(context, release.code, release.sha256, release.notes)
        val version = release.name ?: release.code.toString()
        val size = if (release.size > 0) ", ${(release.size + 500_000) / 1_000_000} МБ" else ""
        // Застосунок відкрито: хай він сам покаже вікно «Є нова версія».
        if (Updater.visible > 0) Updater.emit("found")

        val network = if (Build.VERSION.SDK_INT >= 28) params.network else null
        if (!Updater.mayInstall(context) ||
            !Updater.unmetered(context, network) ||
            !release.auto ||
            Updater.backgroundGaveUp(context, release.code)
        ) {
            Updater.notifyOnce(
                context,
                "available:${release.code}",
                "Вийшла нова версія «Відбій»",
                "Версія $version$size. Натисніть, щоб оновити.",
                Updater.updateIntent(context),
            )
            return
        }
        if (Updater.downloadedCode(context) < release.code) {
            Updater.download(context, release) { cancelled.contains(params.jobId) }
        }
        val code = Updater.downloadedCode(context)
        if (code <= installed) return
        installWhenQuiet(context, code, version)
    }

    /** Файл уже завантажено раніше; застосунок тоді був на екрані. */
    private fun retry() {
        val context = applicationContext
        val code = Updater.downloadedCode(context)
        if (code <= Updater.installedCode(context)) return
        installWhenQuiet(context, code, null)
    }

    private fun installWhenQuiet(context: Context, code: Long, version: String?) {
        if (!Updater.silentPossible(context)) {
            // Android 7–11 або пристрій усе одно питає: сесію з фону не відкриваємо
            // (вона б чекала натиску й накопичувалася). Натиск відкриє застосунок.
            Updater.notifyOnce(
                context,
                "ready:$code",
                "Оновлення «Відбій» завантажено",
                if (version == null) "Натисніть, щоб встановити." else "Версія $version. Натисніть, щоб встановити.",
                Updater.updateIntent(context),
            )
            return
        }
        if (!Updater.quietNow(context)) {
            Updater.scheduleRetry(context, 30L * 60 * 1000)
            return
        }
        Updater.install(context, fromBackground = true, expectedSha = Updater.rememberedSha(context, code))
    }
}
