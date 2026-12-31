package com.abdeen.strobe.speech

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.os.IBinder
import androidx.core.app.NotificationCompat

/**
 * Foreground mediaPlayback service keeping Read Aloud alive when the screen turns off
 * or the user switches apps (Android's equivalent to iOS background audio mode + Now Playing).
 */
class ReadAloudService : Service() {
    override fun onCreate() {
        super.onCreate()
        val mgr = getSystemService(NotificationManager::class.java)
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Read Aloud",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Playback controls for NeuTTS Mini 1 and Kokoro-82M"
        }
        mgr.createNotificationChannel(channel)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "Strobe"
        val engineLabel = intent?.getStringExtra(EXTRA_ENGINE) ?: "Read Aloud"
        val notification: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(engineLabel)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setOngoing(true)
            .build()
        startForeground(NOTIFICATION_ID, notification)
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        const val CHANNEL_ID = "strobe_read_aloud"
        const val NOTIFICATION_ID = 4201
        const val EXTRA_TITLE = "title"
        const val EXTRA_ENGINE = "engine"
    }
}
