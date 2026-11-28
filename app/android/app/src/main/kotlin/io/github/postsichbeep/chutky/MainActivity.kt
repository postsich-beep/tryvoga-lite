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
 * Стежить, чи застосунок на екрані: тихе встановлення закриває його, тому без
 * прямого «Перезапустити зараз» воно стається лише після згортання.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null

    /** Застосунок відкрили з повідомлення «Вийшла нова версія». */
    private var updateRequested = false

    /** Користувач натиснув «Оновити» на Android 12+: поставити, щойно застосунок згорнуто. */
    private var installOnLeave = false
    private var installOnLeaveSha: String? = null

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

    override fun onStart() {
        super.onStart()
        Updater.onActivityStarted()
    }

    override fun onStop() {
        super.onStop()
        Updater.onActivityStopped(this)
        if (isChangingConfigurations) return
        val context = applicationContext
        val now = installOnLeave
        val sha = installOnLeaveSha
        installOnLeave = false
        Thread {
            try {
                if (Updater.downloadedCode(context) <= Updater.installedCode(context)) return@Thread
                if (now) {
                    // Згорнули або вимкнули екран — саме час: користувач погодився й не дивиться.
                    Updater.install(context, fromBackground = true, expectedSha = sha)
                } else if (Updater.silentPossible(context)) {
                    // Файл завантажив фон, а «Оновити» не натискали: поставити, коли застосунок
                    // постоїть згорнутим (Updater.quietNow).
                    Updater.scheduleRetry(context, Updater.QUIET_AFTER_MS + 60_000)
                }
            } catch (e: Exception) {
                Updater.emit("failed:other")
            }
        }.start()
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
                        "install" -> {
                            remember(call.argument<Any>("code"), call.argument<String>("sha256"), call.argument<String>("notes"))
                            install(result, call.argument<String>("sha256"))
                        }
                        "installOnLeave" -> {
                            remember(call.argument<Any>("code"), call.argument<String>("sha256"), call.argument<String>("notes"))
                            installOnLeave = true
                            installOnLeaveSha = call.argument<String>("sha256")
                            result.success(null)
                        }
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
        // Події фону й встановлювача — у Dart (вікно оновлення показує причину).
        Updater.listener = { event -> runOnUiThread { channel?.invokeMethod("event", event) } }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        Updater.listener = null
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun remember(code: Any?, sha256: String?, notes: String?) {
        val number = (code as? Number)?.toLong() ?: return
        Updater.remember(this, number, sha256, notes)
    }

    /**
     * Передає завантажений файл встановлювачу. Якщо Android ще не дозволив цьому
     * застосунку встановлювати оновлення, відкриває перемикач дозволу.
     */
    private fun install(result: MethodChannel.Result, sha256: String?) {
        if (!Updater.mayInstall(this)) {
            startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")),
            )
            result.success("permission")
            return
        }
        val context = applicationContext
        // Звірка SHA-256 і копіювання 37 МБ у сесію — не в головному потоці, щоб екран не завмирав.
        Thread {
            val error = try {
                Updater.install(context, fromBackground = false, expectedSha = sha256)
                null
            } catch (e: Exception) {
                e.message ?: e.javaClass.simpleName
            }
            runOnUiThread {
                when {
                    error == null -> result.success("started")
                    // Сесію створити не вдалося (буває в оболонках виробників), а файл цілий:
                    // системне вікно встановлення, як у збірках до 29.
                    Updater.apk(context).exists() && Updater.legacyInstall(this) -> result.success("started")
                    else -> result.error("update", error, null)
                }
            }
        }.start()
    }
}
