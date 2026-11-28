package io.github.postsichbeep.chutky

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Крім запуску застосунку, дає йому оновлюватися: повідомляє номер встановленої
 * збірки, перевіряє завантажений файл і передає його встановлювачу Android
 * (див. [Updater]). Завантажує файл сам застосунок (lib/update); у фоні — [UpdateJob].
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null

    /** Застосунок відкрили з повідомлення «Вийшла нова версія». */
    private var updateRequested = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        updateRequested = intent?.getBooleanExtra(Updater.EXTRA_UPDATE, false) == true
        try {
            Updater.schedule(this)
        } catch (e: Exception) {
            // Без фонової перевірки оновлення все одно знайдеться, коли застосунок відкрито.
        }
        askNotificationsOnce()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.getBooleanExtra(Updater.EXTRA_UPDATE, false)) {
            updateRequested = true
            channel?.invokeMethod("updateRequested", null)
        }
    }

    /** Android 13+: повідомлення про оновлення потребують дозволу. Питаємо один раз. */
    private fun askNotificationsOnce() {
        if (Build.VERSION.SDK_INT < 33) return
        if (checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val prefs = getSharedPreferences("chutky_update", MODE_PRIVATE)
        if (prefs.getBoolean("asked_notifications", false)) return
        prefs.edit().putBoolean("asked_notifications", true).apply()
        requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 29)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chutky/update").apply {
            setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "versionCode" -> result.success(Updater.installedCode(this@MainActivity))
                        "updateDir" -> result.success(Updater.dir(this@MainActivity).path)
                        "apkVersionCode" -> result.success(Updater.downloadedCode(this@MainActivity))
                        "install" -> install(result)
                        "silent" -> result.success(Updater.silentPossible(this@MainActivity))
                        "takeUpdateRequest" -> {
                            result.success(updateRequested)
                            updateRequested = false
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("update", e.message ?: e.javaClass.simpleName, null)
                }
            }
        }
    }

    /**
     * Передає завантажений файл встановлювачу. Якщо Android ще не дозволив цьому
     * застосунку встановлювати оновлення, відкриває перемикач дозволу.
     */
    private fun install(result: MethodChannel.Result) {
        if (!Updater.mayInstall(this)) {
            startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")),
            )
            result.success("permission")
            return
        }
        // Копіювання 36 МБ у сесію — не в головному потоці, щоб екран не завмирав.
        Thread {
            val outcome = try {
                Updater.install(this, fromBackground = false)
                null
            } catch (e: Exception) {
                e.message ?: e.javaClass.simpleName
            }
            runOnUiThread {
                if (outcome == null) result.success("started") else result.error("update", outcome, null)
            }
        }.start()
    }
}
