package com.homeops.homeops

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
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
