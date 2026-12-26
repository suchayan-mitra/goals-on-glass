package org.goalsonglass.app

import android.app.role.RoleManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private val channelName = "goals_on_glass/device"
    private var beacon: TvBeacon? = null
    private var music: BoardMusic? = null
    private var scanner: BoardScanner? = null
    private val homeRequest = 41
    private var homeAskedAt = 0L
    private val homeAlias get() = ComponentName(this, "$packageName.BoardHome")
    private val isTV get() =
        (resources.configuration.uiMode and Configuration.UI_MODE_TYPE_MASK) ==
            Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)

    private fun offered() =
        packageManager.getComponentEnabledSetting(homeAlias) ==
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED

    private fun offerHome(enable: Boolean) {
        val state = if (enable) PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                    else PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
        packageManager.setComponentEnabledSetting(
            homeAlias, state, PackageManager.DONT_KILL_APP
        )
    }

    // The manifest leaves the screensaver off. It cannot tell a TV from a phone.
    private fun offerDream() {
        val dream = ComponentName(this, PhotoDream::class.java)
        val on = PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        if (packageManager.getComponentEnabledSetting(dream) != on) {
            packageManager.setComponentEnabledSetting(dream, on, PackageManager.DONT_KILL_APP)
        }
    }

    private fun homeState(): String {
        if (!isTV) return "unavailable"
        val enabled = offered()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val roles = getSystemService(RoleManager::class.java)
            if (roles != null && roles.isRoleAvailable(RoleManager.ROLE_HOME)) {
                if (enabled && roles.isRoleHeld(RoleManager.ROLE_HOME)) return "selected"
                return if (enabled) "offered" else "available"
            }
        }
        if (enabled) {
            val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
            val current = home.resolveActivity(packageManager)
            return if (current?.packageName == packageName) "selected" else "offered"
        }
        return if (Intent(Settings.ACTION_HOME_SETTINGS).resolveActivity(packageManager) != null)
            "available" else "unavailable"
    }

    private fun openSettings(intent: Intent): Boolean = try {
        startActivity(intent)
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }

    // Android refuses a role request that does not expect a result, because it
    // cannot tell which app is asking.
    @Suppress("DEPRECATION")
    private fun askForHome(intent: Intent): Boolean = try {
        homeAskedAt = SystemClock.elapsedRealtime()
        startActivityForResult(intent, homeRequest)
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != homeRequest) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        // After earlier refusals Android declines at once and shows nothing.
        // Offer the full Home settings then, so the button always leads somewhere.
        val unseen = SystemClock.elapsedRealtime() - homeAskedAt < 700
        if (resultCode != RESULT_OK && unseen) {
            openSettings(Intent(Settings.ACTION_HOME_SETTINGS))
        }
    }

    // Android makes the choice. Never disable another launcher or intercept boot.
    private fun chooseHome(): Boolean {
        if (!isTV) return false
        val wasOffered = offered()
        var opened = false
        try {
            if (!wasOffered) offerHome(true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val roles = getSystemService(RoleManager::class.java)
                if (roles != null && roles.isRoleAvailable(RoleManager.ROLE_HOME) &&
                    !roles.isRoleHeld(RoleManager.ROLE_HOME)) {
                    opened = askForHome(roles.createRequestRoleIntent(RoleManager.ROLE_HOME))
                }
            }
            if (!opened) opened = openSettings(Intent(Settings.ACTION_HOME_SETTINGS))
            return opened
        } finally {
            if (!wasOffered && !opened) offerHome(false)
        }
    }

    // Android gives the Home app a task of its own, beside one opened from the
    // app row. Two copies would each hold a board and save over the other. An
    // instance in this same task is Android restarting this one: leave it.
    override fun onCreate(savedInstanceState: Bundle?) {
        if (isTV) {
            running.get()
                ?.takeIf { it !== this && !it.isDestroyed && it.taskId != taskId }
                ?.finishAndRemoveTask()
            running = WeakReference(this)
            offerDream()
        }
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "isTV" -> result.success(isTV)
                        "homeState" -> result.success(homeState())
                        "chooseHome" -> result.success(chooseHome())
                        "removeHome" -> {
                            if (offered()) offerHome(false)
                            result.success(true)
                        }
                        "tvSettings" -> result.success(openSettings(Intent(Settings.ACTION_SETTINGS)))
                        "dreamSettings" -> result.success(
                            isTV && openSettings(Intent(Settings.ACTION_DREAM_SETTINGS))
                        )
                        else -> result.notImplemented()
                    }
                } catch (_: RuntimeException) {
                    result.error("unavailable", "This TV restricts Home settings.", null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "goals_on_glass/host")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // An old TV can take a moment over this. Keep the screen moving.
                    "identity" -> thread(name = "tv-identity") {
                        val made = runCatching { TvIdentity.make() }
                        runOnUiThread {
                            made.fold(result::success) {
                                result.error("unavailable", "This TV could not make a key.", null)
                            }
                        }
                    }
                    "announce" -> {
                        val name = call.argument<String>("name")
                        val port = call.argument<Int>("port")
                        if (name == null || port == null) {
                            result.error("invalid", null, null)
                        } else {
                            val on = beacon ?: TvBeacon(this).also { beacon = it }
                            result.success(on.announce(name, port))
                        }
                    }
                    "withdraw" -> {
                        beacon?.withdraw()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "goals_on_glass/qr")
            .setMethodCallHandler { call, result ->
                when {
                    call.method != "scan" -> result.notImplemented()
                    // A TV shows codes. It never reads one.
                    isTV -> result.error("unavailable", null, null)
                    else -> (scanner ?: BoardScanner(this).also { scanner = it }).scan(result)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "goals_on_glass/music")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "play" -> {
                        val on = music ?: BoardMusic(this).also { music = it }
                        on.play(
                            call.argument<List<String>>("sources").orEmpty(),
                            call.argument<Double>("volume")?.toFloat() ?: 1f,
                        )
                        result.success(null)
                    }
                    "pause" -> {
                        music?.pause()
                        result.success(null)
                    }
                    "stop" -> {
                        music?.stop()
                        result.success(null)
                    }
                    "check" -> {
                        val path = call.arguments as String
                        thread(name = "music-check") {
                            val fine = BoardMusic.playable(applicationContext, path)
                            runOnUiThread { result.success(fine) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onStop() {
        music?.pauseNow()
        super.onStop()
    }

    override fun onDestroy() {
        beacon?.withdraw()
        music?.close()
        scanner?.close()
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (isTV && intent.action == Intent.ACTION_MAIN &&
            (intent.hasCategory(Intent.CATEGORY_HOME) ||
             intent.hasCategory(Intent.CATEGORY_LEANBACK_LAUNCHER) ||
             intent.hasCategory(Intent.CATEGORY_LAUNCHER))) {
            flutterEngine?.let {
                MethodChannel(it.dartExecutor.binaryMessenger, channelName)
                    .invokeMethod("tvOpened", null)
            }
        }
    }

    private companion object {
        var running = WeakReference<MainActivity>(null)
    }
}
