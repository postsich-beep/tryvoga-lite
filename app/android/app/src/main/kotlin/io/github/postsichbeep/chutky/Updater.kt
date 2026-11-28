package io.github.postsichbeep.chutky

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicLong

/**
 * Самооновлення тестових збірок без магазину: перевірити, завантажити, встановити.
 *
 * Встановлення йде через PackageInstaller (сесію), а не через відкриття файла:
 * - на Android 12 і новіших застосунок, що оновлює сам себе, з дозволом
 *   UPDATE_PACKAGES_WITHOUT_USER_ACTION ставить оновлення без вікна підтвердження,
 *   якщо користувач колись дозволив йому встановлювати застосунки
 *   (умови — у документації SessionParams.setRequireUserAction);
 * - на старіших Android система показує звичайне вікно «Оновити?».
 * Android сам перевіряє, що оновлення підписане тим самим ключем, що й встановлена версія;
 * SHA-256 з version.json ловить пошкоджений чи обірваний файл ще до встановлення.
 *
 * Головне правило: тихе встановлення закриває застосунок, тому воно ніколи не
 * починається, поки застосунок на екрані. Лише коли його згорнули (і екран вимкнено
 * або минуло [QUIET_AFTER_MS]), або коли користувач сам натиснув «Перезапустити зараз».
 */
object Updater {
    const val BASE_URL = "https://github.com/postsich-beep/tryvoga-lite/releases/download/test"
    const val FILE_NAME = ApkProvider.FILE_NAME

    /** Позначка в запуску з повідомлення: одразу оновити. */
    const val EXTRA_UPDATE = "chutky.update"

    /** Фонова перевірка раз на кілька годин. */
    const val JOB_ID = 2911

    /** Одноразова спроба поставити вже завантажене оновлення, коли застосунок не на екрані. */
    const val RETRY_JOB_ID = 2912

    /** Скільки застосунок має бути згорнутим (за увімкненого екрана), щоб оновлення його не перервало. */
    const val QUIET_AFTER_MS = 15L * 60 * 1000

    /** Канал зі звуком зі збірки 29: прибирається, бо важливість каналу змінити не можна. */
    private const val OLD_CHANNEL = "updates"

    /** Тихий канал: без звуку й вібрації — нічне «оновлено» не сплутати з тривогою. */
    private const val CHANNEL = "updates_quiet"
    private const val NOTIFY_ID = 29

    /** Як часто фонова перевірка дивиться, чи вийшла нова версія. */
    private const val CHECK_EVERY_MS = 3L * 60 * 60 * 1000

    /** Після стількох невдач поспіль фон більше не пробує ту саму збірку (лише вручну). */
    private const val MAX_FAILURES = 2

    /** Те саме повідомлення — не частіше ніж раз на добу. */
    private const val NOTIFY_AGAIN_MS = 24L * 60 * 60 * 1000

    /** Що каже version.json. Усе, крім code, необов'язкове: старі файли версії теж читаються. */
    data class Release(
        val code: Long,
        val name: String?,
        val sha256: String?,
        val size: Long,
        val notes: String?,
        /** false — аварійний вимикач: фон лише повідомляє, сам не ставить. */
        val auto: Boolean,
    )

    fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences("chutky_update", Context.MODE_PRIVATE)

    fun dir(context: Context): File = File(context.cacheDir, "upd").apply { mkdirs() }

    fun apk(context: Context): File = File(dir(context), FILE_NAME)

    // ---------- Чи видно застосунок ----------

    /** Скільки екранів застосунку зараз видно (MainActivity.onStart/onStop). */
    @Volatile
    var visible = 0
        private set

    fun onActivityStarted() {
        visible++
    }

    fun onActivityStopped(context: Context) {
        visible = maxOf(0, visible - 1)
        prefs(context).edit().putLong("last_visible", System.currentTimeMillis()).apply()
    }

    /**
     * Чи можна зараз непомітно перезапустити застосунок: його не видно, і або екран
     * вимкнено, або застосунок уже давно згорнутий.
     */
    fun quietNow(context: Context): Boolean {
        if (visible > 0) return false
        val power = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        if (power != null && !power.isInteractive) return true
        val last = prefs(context).getLong("last_visible", 0)
        return System.currentTimeMillis() - last > QUIET_AFTER_MS
    }

    /** Слухач подій для відкритого застосунку (MainActivity → Dart): "found", "pending", "failed:<причина>". */
    @Volatile
    var listener: ((String) -> Unit)? = null

    fun emit(event: String) {
        try {
            listener?.invoke(event)
        } catch (e: Exception) {
            // Застосунок закривається: подію ніхто не чекає.
        }
    }

    // ---------- Версії ----------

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

    /**
     * Чи стане оновлення без вікна підтвердження: Android 12+, дозвіл є, і цей пристрій
     * на цій версії Android не просив підтвердження попри USER_ACTION_NOT_REQUIRED
     * (так буває в оболонках виробників, напр. MIUI).
     */
    fun silentPossible(context: Context): Boolean =
        Build.VERSION.SDK_INT >= 31 &&
            mayInstall(context) &&
            prefs(context).getInt("silent_refused_sdk", 0) != Build.VERSION.SDK_INT

    fun markSilentRefused(context: Context) {
        prefs(context).edit().putInt("silent_refused_sdk", Build.VERSION.SDK_INT).apply()
    }

    /** Запам'ятати, що за збірка в дорозі: SHA-256 — для перевірки, «Що нового» — для повідомлення «Оновлено». */
    fun remember(context: Context, code: Long, sha256: String?, notes: String?) {
        prefs(context).edit()
            .putLong("rel_code", code)
            .putString("rel_sha", sha256?.lowercase())
            .putString("rel_notes", notes)
            .apply()
    }

    fun rememberedSha(context: Context, code: Long): String? {
        val p = prefs(context)
        return if (p.getLong("rel_code", -1) == code) p.getString("rel_sha", null) else null
    }

    fun rememberedNotes(context: Context, code: Long): String? {
        val p = prefs(context)
        return if (p.getLong("rel_code", -1) == code) p.getString("rel_notes", null) else null
    }

    fun recordFailure(context: Context, code: Long) {
        val p = prefs(context)
        val count = if (p.getLong("failed_code", -1) == code) p.getInt("failed_count", 0) + 1 else 1
        p.edit().putLong("failed_code", code).putInt("failed_count", count).apply()
    }

    fun backgroundGaveUp(context: Context, code: Long): Boolean {
        val p = prefs(context)
        return p.getLong("failed_code", -1) == code && p.getInt("failed_count", 0) >= MAX_FAILURES
    }

    /** Після оновлення: прибрати файли й лічильники. */
    fun cleanup(context: Context) {
        dir(context).listFiles()?.forEach { it.delete() }
        prefs(context).edit()
            .remove("failed_code")
            .remove("failed_count")
            .remove("notified_key")
            .remove("notified_at")
            .apply()
        installFinished()
    }

    // ---------- Мережа ----------

    /** Остання збірка або null, якщо дізнатися не вдалося. */
    fun latest(): Release? {
        val connection = URL("$BASE_URL/version.json").openConnection() as HttpURLConnection
        return try {
            connection.connectTimeout = 15_000
            connection.readTimeout = 15_000
            connection.useCaches = false
            if (connection.responseCode != 200) return null
            val json = JSONObject(connection.inputStream.bufferedReader().use { it.readText() })
            val code = json.optLong("code", -1)
            if (code <= 0) return null
            Release(
                code = code,
                name = json.optString("name").ifEmpty { null },
                sha256 = json.optString("sha256").lowercase().takeIf { it.length == 64 },
                size = json.optLong("size", -1),
                notes = json.optString("notes").trim().ifEmpty { null },
                auto = json.optBoolean("auto", true),
            )
        } catch (e: Exception) {
            null
        } finally {
            connection.disconnect()
        }
    }

    /**
     * Завантажує збірку у власний тимчасовий файл (не той, у який пише застосунок),
     * звіряє довжину, розмір і SHA-256 з version.json і лише тоді підміняє файл.
     * Обірване чи зіпсоване завантаження видаляється й не блокує наступну спробу.
     */
    fun download(context: Context, release: Release, cancelled: () -> Boolean = { false }) {
        val part = File(dir(context), "$FILE_NAME.job.part")
        val digest = MessageDigest.getInstance("SHA-256")
        var received = 0L
        val connection = URL("$BASE_URL/$FILE_NAME").openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = 30_000
            connection.readTimeout = 60_000
            connection.useCaches = false
            if (connection.responseCode != 200) throw IOException("HTTP ${connection.responseCode}")
            val total = connection.contentLengthLong
            // Файл у кеші + копія в сесії встановлення + розпакована програма.
            if (total > 0 && dir(context).usableSpace < total * 3) throw IOException("мало місця")
            connection.inputStream.use { input ->
                part.outputStream().use { out ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        if (cancelled()) throw IOException("скасовано")
                        val n = input.read(buffer)
                        if (n < 0) break
                        out.write(buffer, 0, n)
                        digest.update(buffer, 0, n)
                        received += n
                    }
                    out.fd.sync()
                }
            }
            if (total > 0 && received != total) throw IOException("обірвалося: $received з $total")
            if (release.size > 0 && received != release.size) throw IOException("розмір не збігається")
            if (release.sha256 != null && hex(digest.digest()) != release.sha256) {
                throw IOException("SHA-256 не збігається")
            }
            if (!part.renameTo(apk(context))) throw IOException("не вдалося зберегти файл")
        } catch (e: Exception) {
            part.delete()
            throw e
        } finally {
            connection.disconnect()
        }
    }

    fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                digest.update(buffer, 0, n)
            }
        }
        return hex(digest.digest())
    }

    private fun hex(bytes: ByteArray): String = bytes.joinToString("") { "%02x".format(it) }

    /** Чи мережа без ліміту (Wi-Fi, безлімітний 5G). [network] — мережа, яку JobScheduler дав завданню. */
    fun unmetered(context: Context, network: Network? = null): Boolean {
        val connectivity =
            context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return false
        val net = network ?: connectivity.activeNetwork ?: return false
        val caps = connectivity.getNetworkCapabilities(net) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) ||
            (Build.VERSION.SDK_INT >= 30 &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_TEMPORARILY_NOT_METERED))
    }

    // ---------- Встановлення ----------

    /** Коли почалася поточна спроба (elapsedRealtime); 0 — жодна не триває. */
    private val busySince = AtomicLong(0)

    /** Відповідь встановлювача прийшла (будь-яка, крім успіху): можна пробувати знову. */
    fun installFinished() {
        busySince.set(0)
    }

    /**
     * Передає завантажений файл встановлювачу Android. Результат приходить
     * у [InstallReceiver]: успіх, помилка або «потрібне підтвердження».
     * [expectedSha] — з version.json; якщо файл не збігається, його видалено й кинуто
     * IOException: наступна спроба завантажить файл заново.
     * Друга спроба, поки перша ще триває (до 2 хв), тихо пропускається.
     */
    fun install(context: Context, fromBackground: Boolean, expectedSha: String?) {
        val now = SystemClock.elapsedRealtime()
        val previous = busySince.get()
        if (previous != 0L && now - previous < 120_000) return
        if (!busySince.compareAndSet(previous, now)) return
        try {
            val file = apk(context)
            if (expectedSha != null && sha256(file) != expectedSha.lowercase()) {
                file.delete()
                throw IOException("файл оновлення пошкоджено, його буде завантажено заново")
            }
            val code = downloadedCode(context)
            val installer = context.packageManager.packageInstaller
            // Сесії від попередніх спроб (не підтверджені, перервані) інакше накопичуються
            // і врешті Android відмовляє створювати нові.
            for (old in installer.mySessions) {
                try {
                    installer.abandonSession(old.sessionId)
                } catch (e: Exception) {
                    // Сесія вже завершилася.
                }
            }
            val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
            params.setAppPackageName(context.packageName)
            params.setSize(file.length())
            if (Build.VERSION.SDK_INT >= 26) {
                params.setInstallReason(PackageManager.INSTALL_REASON_USER)
            }
            if (Build.VERSION.SDK_INT >= 31) {
                params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
            }
            val id = installer.createSession(params)
            try {
                installer.openSession(id).use { session ->
                    session.openWrite(FILE_NAME, 0, file.length()).use { out ->
                        file.inputStream().use { it.copyTo(out, 64 * 1024) }
                        session.fsync(out)
                    }
                    val intent = Intent(context, InstallReceiver::class.java)
                        .setAction(InstallReceiver.ACTION)
                        .setPackage(context.packageName)
                        .putExtra(InstallReceiver.EXTRA_BACKGROUND, fromBackground)
                        .putExtra(InstallReceiver.EXTRA_CODE, code)
                    // Система дописує в намір стан встановлення, тому він має бути змінним
                    // (намір явний — Android 14+ це дозволяє).
                    val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                        (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
                    val status = PendingIntent.getBroadcast(context, id, intent, flags)
                    session.commit(status.intentSender)
                }
            } catch (e: Exception) {
                try {
                    installer.abandonSession(id)
                } catch (ignored: Exception) {
                    // Сесію вже закрито.
                }
                throw e
            }
        } catch (e: Exception) {
            busySince.set(0)
            throw e
        }
    }

    /**
     * Запасний шлях, як у збірках до 29: системне вікно встановлення з файла
     * (через [ApkProvider]). Лише коли застосунок на екрані.
     */
    fun legacyInstall(context: Context): Boolean = try {
        val uri = Uri.parse("content://${context.packageName}.apk/$FILE_NAME")
        context.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, ApkProvider.MIME)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        true
    } catch (e: Exception) {
        false
    }

    // ---------- Розклад ----------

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

    /** Поставити вже завантажене оновлення пізніше, коли застосунок не на екрані. */
    fun scheduleRetry(context: Context, delayMs: Long) {
        val scheduler = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler ?: return
        val builder = JobInfo.Builder(RETRY_JOB_ID, ComponentName(context, UpdateJob::class.java))
            .setMinimumLatency(delayMs)
            .setPersisted(true)
        if (Build.VERSION.SDK_INT >= 26) {
            builder.setRequiresBatteryNotLow(true)
        }
        scheduler.schedule(builder.build())
    }

    // ---------- Повідомлення ----------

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
            manager.deleteNotificationChannel(OLD_CHANNEL)
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Оновлення застосунку", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Нова версія вийшла або встановилася. Без звуку."
                },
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
            Notification.Builder(context, CHANNEL)
        } else {
            Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
        }
        val notification = builder
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(pending)
            .setOnlyAlertOnce(true)
            .setAutoCancel(true)
            .build()
        manager.notify(NOTIFY_ID, notification)
    }

    /** Те саме повідомлення ([key]) — не частіше ніж раз на добу, а не щоразу з фоновою перевіркою. */
    fun notifyOnce(context: Context, key: String, title: String, text: String, action: Intent? = null) {
        val p = prefs(context)
        val now = System.currentTimeMillis()
        if (p.getString("notified_key", null) == key && now - p.getLong("notified_at", 0) < NOTIFY_AGAIN_MS) {
            return
        }
        p.edit().putString("notified_key", key).putLong("notified_at", now).apply()
        notify(context, title, text, action)
    }

    /** Запуск застосунку з позначкою «оновити». */
    fun updateIntent(context: Context): Intent =
        Intent(context, MainActivity::class.java)
            .putExtra(EXTRA_UPDATE, true)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
}
