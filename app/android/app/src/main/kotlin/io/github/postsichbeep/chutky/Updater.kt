package io.github.postsichbeep.chutky

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.os.Build
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/**
 * Самооновлення тестових збірок без магазину: перевірити, завантажити, встановити.
 *
 * Встановлення йде через PackageInstaller (сесію), а не через відкриття файла:
 * - на Android 12 і новіших застосунок, що оновлює сам себе, з дозволом
 *   UPDATE_PACKAGES_WITHOUT_USER_ACTION ставить оновлення без вікна підтвердження,
 *   якщо користувач колись дозволив йому встановлювати застосунки;
 * - на старіших Android система показує звичайне вікно «Оновити?».
 * Android сам перевіряє, що оновлення підписане тим самим ключем, що й встановлена версія.
 */
object Updater {
    const val BASE_URL = "https://github.com/postsich-beep/tryvoga-lite/releases/download/test"
    const val FILE_NAME = ApkProvider.FILE_NAME

    /** Позначка в запуску з повідомлення: одразу оновити. */
    const val EXTRA_UPDATE = "chutky.update"

    private const val CHANNEL = "updates"
    private const val NOTIFY_ID = 29
    private const val JOB_ID = 2911

    /** Як часто фонова перевірка дивиться, чи вийшла нова версія. */
    private const val CHECK_EVERY_MS = 3L * 60 * 60 * 1000

    fun dir(context: Context): File = File(context.cacheDir, "upd").apply { mkdirs() }

    fun apk(context: Context): File = File(dir(context), FILE_NAME)

    @Suppress("DEPRECATION")
    fun installedCode(context: Context): Long {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        return if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
    }

    /** Номер збірки завантаженого файла, якщо це справді наш застосунок; інакше -1. */
    @Suppress("DEPRECATION")
    fun downloadedCode(context: Context): Long {
        val file = apk(context)
        if (!file.exists() || file.length() < 100_000) return -1
        val info = context.packageManager.getPackageArchiveInfo(file.path, 0) ?: return -1
        if (info.packageName != context.packageName) return -1
        return if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
    }

    /** Чи дозволив користувач цьому застосунку встановлювати застосунки. */
    fun mayInstall(context: Context): Boolean =
        Build.VERSION.SDK_INT < 26 || context.packageManager.canRequestPackageInstalls()

    /** Чи стане оновлення без вікна підтвердження (Android 12+). */
    fun silentPossible(context: Context): Boolean = Build.VERSION.SDK_INT >= 31 && mayInstall(context)

    /**
     * Передає завантажений файл встановлювачу Android. Результат приходить
     * у [InstallReceiver]: успіх, помилка або «потрібне підтвердження».
     */
    fun install(context: Context, fromBackground: Boolean) {
        val file = apk(context)
        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(context.packageName)
        if (Build.VERSION.SDK_INT >= 31) {
            params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        params.setSize(file.length())
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                session.openWrite(FILE_NAME, 0, file.length()).use { out ->
                    file.inputStream().use { it.copyTo(out) }
                    session.fsync(out)
                }
                val intent = Intent(context, InstallReceiver::class.java)
                    .setAction(InstallReceiver.ACTION)
                    .setPackage(context.packageName)
                    .putExtra(InstallReceiver.EXTRA_BACKGROUND, fromBackground)
                // Система дописує в намір стан встановлення, тому він має бути змінним.
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
                val status = PendingIntent.getBroadcast(context, id, intent, flags)
                session.commit(status.intentSender)
            }
        } catch (e: Exception) {
            installer.abandonSession(id)
            throw e
        }
    }

    /** Остання збірка: номер і назва, або null, якщо дізнатися не вдалося. */
    fun latest(): Pair<Long, String?>? {
        val connection = URL("$BASE_URL/version.json").openConnection() as HttpURLConnection
        return try {
            connection.connectTimeout = 15_000
            connection.readTimeout = 15_000
            if (connection.responseCode != 200) return null
            val json = JSONObject(connection.inputStream.bufferedReader().use { it.readText() })
            val code = json.optLong("code", -1)
            if (code <= 0) null else code to json.optString("name").ifEmpty { null }
        } catch (e: Exception) {
            null
        } finally {
            connection.disconnect()
        }
    }

    /** Завантажує нову збірку у тимчасовий файл і лише потім підміняє старий. */
    fun download(context: Context) {
        val part = File(dir(context), "$FILE_NAME.part")
        val connection = URL("$BASE_URL/$FILE_NAME").openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = 30_000
            connection.readTimeout = 60_000
            if (connection.responseCode != 200) throw IllegalStateException("HTTP ${connection.responseCode}")
            connection.inputStream.use { input -> part.outputStream().use { input.copyTo(it) } }
        } finally {
            connection.disconnect()
        }
        val target = apk(context)
        if (target.exists()) target.delete()
        if (!part.renameTo(target)) throw IllegalStateException("не вдалося зберегти файл")
    }

    fun unmetered(context: Context): Boolean {
        val connectivity =
            context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return false
        return !connectivity.isActiveNetworkMetered
    }

    /** Фонова перевірка раз на кілька годин, коли є інтернет. */
    fun schedule(context: Context) {
        // getPendingJob з'явився в Android 7; на старіших оновлення шукається, коли застосунок відкрито.
        if (Build.VERSION.SDK_INT < 24) return
        val scheduler = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler ?: return
        if (scheduler.getPendingJob(JOB_ID) != null) return
        val job = JobInfo.Builder(JOB_ID, ComponentName(context, UpdateJob::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setPeriodic(CHECK_EVERY_MS)
            .setPersisted(true)
            .build()
        scheduler.schedule(job)
    }

    /** Повідомлення про оновлення. [action] — що відкрити натиском; null — сам застосунок. */
    fun notify(context: Context, title: String, text: String, action: Intent? = null) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Оновлення застосунку", NotificationManager.IMPORTANCE_DEFAULT),
            )
        }
        val open = action ?: Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val pending = PendingIntent.getActivity(
            context,
            NOTIFY_ID,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            android.app.Notification.Builder(context, CHANNEL)
        } else {
            android.app.Notification.Builder(context)
        }
        val notification = builder
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(android.app.Notification.BigTextStyle().bigText(text))
            .setContentIntent(pending)
            .setAutoCancel(true)
            .build()
        manager.notify(NOTIFY_ID, notification)
    }

    /** Запуск застосунку з позначкою «оновити». */
    fun updateIntent(context: Context): Intent =
        Intent(context, MainActivity::class.java)
            .putExtra(EXTRA_UPDATE, true)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
}
