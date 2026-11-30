package com.homeops.homeops

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.os.Build
import android.os.IBinder

/**
 * Keeps HomeOps running while another app (VLC or another player) plays a
 * file that HomeOps streams from a server. Without it Android may freeze or
 * stop HomeOps in the background and the video would stop. Shows an ongoing
 * notification with a Stop button.
 */
class StreamService : Service() {
    companion object {
        const val ACTION_STOP = "com.homeops.homeops.STOP_STREAM"
        const val EXTRA_TITLE = "title"
        const val EXTRA_HEADLINE = "headline"
        private const val CHANNEL_ID = "streaming"
        private const val NOTIFICATION_ID = 4711

        /** Set by MainActivity: tells the Dart side to end all streams. */
        @Volatile
        var onStopRequested: (() -> Unit)? = null

        fun start(context: Context, title: String, headline: String = "HomeOps is streaming") {
            val intent = Intent(context, StreamService::class.java)
                .putExtra(EXTRA_TITLE, title)
                .putExtra(EXTRA_HEADLINE, headline)
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, StreamService::class.java))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            onStopRequested?.invoke()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        val title = intent?.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() } ?: "a file"
        val headline = intent?.getStringExtra(EXTRA_HEADLINE)?.takeIf { it.isNotBlank() } ?: "HomeOps is streaming"
        ensureChannel()
        val notification = buildNotification(headline, title)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // HomeOps was swiped away: the stream cannot continue without it.
        onStopRequested?.invoke()
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(CHANNEL_ID, "Streaming to a player", NotificationManager.IMPORTANCE_LOW)
        channel.description = "Shown while HomeOps streams a file from a server to VLC or another player."
        channel.setShowBadge(false)
        nm.createNotificationChannel(channel)
    }

    private fun buildNotification(headline: String, title: String): Notification {
        val stop = PendingIntent.getService(
            this, 1,
            Intent(this, StreamService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val open = PendingIntent.getActivity(
            this, 2,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL_ID) else @Suppress("DEPRECATION") Notification.Builder(this)
        return builder
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(headline)
            .setContentText(title)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
            .addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(this, android.R.drawable.ic_menu_close_clear_cancel),
                    "Stop",
                    stop,
                ).build(),
            )
            .build()
    }
}
