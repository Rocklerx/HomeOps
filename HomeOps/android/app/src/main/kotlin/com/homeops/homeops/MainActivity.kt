package com.homeops.homeops

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.media.MediaRouter
import android.media.MediaRouter2
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.WindowManager
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import java.io.File
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// 1.7.0: AudioServiceActivity (a FlutterActivity) shares its Flutter engine
// with the music service, so the song, the lock screen and the notification
// buttons go on when this screen closes.
class MainActivity : AudioServiceActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null
    private var mediaChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Android drops incoming multicast packets unless an app holds a Wi-Fi
        // multicast lock, so mDNS discovery acquires it only while browsing.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "homeops/multicast").setMethodCallHandler { call, result ->
            when (call.method) {
                "acquire" -> {
                    val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                    if (wifi == null) {
                        result.success(false)
                    } else {
                        val lock = multicastLock ?: wifi.createMulticastLock("homeops-mdns").also {
                            it.setReferenceCounted(false)
                            multicastLock = it
                        }
                        lock.acquire()
                        result.success(true)
                    }
                }
                "release" -> {
                    multicastLock?.let { if (it.isHeld) it.release() }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // "Play in VLC": hands a stream link (http://127.0.0.1:<port>/...)
        // to VLC, or to the system's list of players when VLC is missing.
        val media = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "homeops/media")
        mediaChannel = media
        StreamService.onStopRequested = {
            Handler(Looper.getMainLooper()).post { mediaChannel?.invokeMethod("stopRequested", null) }
        }
        media.setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> {
                    val url = call.argument<String>("url")
                    val mime = call.argument<String>("mime") ?: "video/*"
                    val title = call.argument<String>("title") ?: ""
                    if (url == null || !url.startsWith("http://127.0.0.1:")) {
                        result.success("none")
                    } else {
                        result.success(openInPlayer(Uri.parse(url), mime, title))
                    }
                }
                "startService" -> {
                    askNotificationPermission()
                    StreamService.start(
                        applicationContext,
                        call.argument<String>("title") ?: "",
                        call.argument<String>("headline") ?: "HomeOps is streaming",
                    )
                    result.success(true)
                }
                "stopService" -> {
                    StreamService.stop(applicationContext)
                    result.success(true)
                }
                "deviceName" -> result.success(listOf(Build.MANUFACTURER, Build.MODEL).filter { it.isNotBlank() }.joinToString(" "))
                // Night clock: the screen stays on only while it is shown.
                "keepScreenOn" -> {
                    if (call.argument<Boolean>("on") == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // 1.7.0 music: the speaker button opens Android's own output
        // switcher, as other music apps do (owner: "route it just like the
        // native player do").
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "homeops/route").setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> result.success(showOutputSwitcher())
                "current" -> result.success(currentRoute())
                else -> result.notImplemented()
            }
        }

        // 1.7.0 app icons (Settings > Display > App icon): one launcher entry
        // (activity-alias) per icon in the manifest.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "homeops/icon").setMethodCallHandler { call, result ->
            when (call.method) {
                "current" -> result.success(currentIcon())
                "set" -> result.success(setIcon(call.argument<String>("name") ?: ""))
                else -> result.notImplemented()
            }
        }

        // 1.8.0 notifications with sound: when the phone keeps HomeOps'
        // notifications silent, HomeOps opens the phone's own page for them
        // (only the person can turn the sound on there).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "homeops/notify").setMethodCallHandler { call, result ->
            when (call.method) {
                "openSettings" -> result.success(openNotificationSettings())
                else -> result.notImplemented()
            }
        }

        // 1.8.0 updates from GitHub: HomeOps has downloaded the APK and
        // checked it against the release's signed checksums; Android's own
        // installer installs it (and refuses an APK not signed like this app).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "homeops/update").setMethodCallHandler { call, result ->
            when (call.method) {
                "canInstall" -> result.success(Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls())
                "allowInstalls" -> result.success(openInstallPermission())
                "install" -> result.success(installUpdate(call.argument<String>("path")))
                else -> result.notImplemented()
            }
        }
    }

    /** Android 8+: "Install unknown apps" for HomeOps (asked once). */
    private fun openInstallPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        return try {
            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    /** Opens the installer for an APK in HomeOps' own updates folder only. */
    private fun installUpdate(path: String?): String {
        if (path == null) return "no file"
        val dir = File(filesDir, "updates").canonicalFile
        val apk = File(path).canonicalFile
        if (apk.parentFile != dir || !apk.name.endsWith(".apk") || !apk.isFile) return "not an update file"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) return "not allowed"
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            startActivity(intent)
            "started"
        } catch (e: ActivityNotFoundException) {
            "no installer"
        }
    }

    private fun openNotificationSettings(): Boolean {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
        }
        return try {
            startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    private fun iconComponent(icon: String) = ComponentName(packageName, "com.homeops.homeops.Icon$icon")

    /** The icon whose launcher entry is on (Classic as the manifest says). */
    private fun currentIcon(): String {
        for (icon in ICONS) {
            val on = when (packageManager.getComponentEnabledSetting(iconComponent(icon))) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
                PackageManager.COMPONENT_ENABLED_STATE_DEFAULT -> icon == ICONS.first()
                else -> false
            }
            if (on) return icon
        }
        return ICONS.first()
    }

    /** Switches the new icon's entry on first, then the others off (never no entry). */
    private fun setIcon(icon: String): Boolean {
        if (icon !in ICONS) return false
        val pm = packageManager
        pm.setComponentEnabledSetting(iconComponent(icon), PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
        for (other in ICONS) {
            if (other != icon) {
                pm.setComponentEnabledSetting(iconComponent(other), PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
            }
        }
        return true
    }

    companion object {
        /** As the activity-alias names in the manifest (.Icon<Name>). */
        private val ICONS = listOf("Classic", "Midnight", "Glass", "Sunset", "Aurora", "Forest", "Terminal", "Light", "Dark", "Gold")
    }

    /**
     * The system's picker of where the sound plays (Bluetooth, cast
     * speakers, this phone), in the order AndroidX MediaRouter tries it:
     * Android 14+ MediaRouter2, Android 12-13 the System UI dialog, Android
     * 11 the Settings panel, else the Bluetooth settings.
     */
    private fun showOutputSwitcher(): Boolean {
        if (Build.VERSION.SDK_INT >= 34) {
            try {
                if (MediaRouter2.getInstance(this).showSystemOutputSwitcher()) return true
            } catch (_: Exception) {
            }
        }
        if (Build.VERSION.SDK_INT >= 31) {
            val intent = Intent("com.android.systemui.action.LAUNCH_MEDIA_OUTPUT_DIALOG")
                .setPackage("com.android.systemui")
                .putExtra("package_name", packageName)
            if (fromSystem(packageManager.queryBroadcastReceivers(intent, 0))) {
                sendBroadcast(intent)
                return true
            }
        }
        if (Build.VERSION.SDK_INT >= 30) {
            val intent = Intent("com.android.settings.panel.action.MEDIA_OUTPUT")
                .putExtra("com.android.settings.panel.extra.PACKAGE_NAME", packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (fromSystem(packageManager.queryIntentActivities(intent, 0))) {
                try {
                    startActivity(intent)
                    return true
                } catch (_: ActivityNotFoundException) {
                } catch (_: SecurityException) {
                }
            }
        }
        return try {
            startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    /** Only the system's own handlers (not another app that claims the intent). */
    private fun fromSystem(list: List<ResolveInfo>): Boolean = list.any {
        val flags = it.activityInfo?.applicationInfo?.flags ?: 0
        flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0
    }

    /** The name of where the sound plays now, or null for this device itself. */
    private fun currentRoute(): String? {
        val router = getSystemService(Context.MEDIA_ROUTER_SERVICE) as? MediaRouter ?: return null
        val route = router.getSelectedRoute(MediaRouter.ROUTE_TYPE_LIVE_AUDIO) ?: return null
        if (route == router.defaultRoute) return null
        return route.getName(this)?.toString()?.takeIf { it.isNotBlank() }
    }

    private fun openInPlayer(uri: Uri, mime: String, title: String): String {
        val view = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime)
            putExtra("title", title)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        try {
            startActivity(Intent(view).setPackage("org.videolan.vlc"))
            return "vlc"
        } catch (_: ActivityNotFoundException) {
        } catch (_: SecurityException) {
        }
        return try {
            startActivity(Intent.createChooser(view, "Play with").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            "chooser"
        } catch (_: ActivityNotFoundException) {
            "none"
        }
    }

    /** Android 13+: the streaming notification needs this permission. */
    private fun askNotificationPermission() {
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7)
        }
    }

    override fun onDestroy() {
        multicastLock?.let { if (it.isHeld) it.release() }
        if (isFinishing) {
            StreamService.onStopRequested = null
            StreamService.stop(applicationContext)
        }
        mediaChannel = null
        super.onDestroy()
    }
}
