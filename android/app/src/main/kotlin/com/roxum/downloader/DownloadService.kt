package com.roxum.downloader

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import io.flutter.plugin.common.EventChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

class DownloadService : Service() {

    data class Request(
        val taskId: String,
        val url: String,
        val path: String,
        val name: String,
    )

    private class CancelledException : IOException("cancelled")

    companion object {
        const val ACTION_START = "com.roxum.downloader.START"
        const val ACTION_CANCEL = "com.roxum.downloader.CANCEL"
        const val EXTRA_TASK_ID = "taskId"
        const val EXTRA_URL = "url"
        const val EXTRA_PATH = "path"
        const val EXTRA_NAME = "name"

        private const val CHANNEL_ID = "downloads"
        private const val FOREGROUND_ID = 4001
        private const val REQUEST_OPEN_APP = 1

        @Volatile
        var eventSink: EventChannel.EventSink? = null

        private val mainHandler = Handler(Looper.getMainLooper())

        fun emit(event: Map<String, Any?>) {
            mainHandler.post { eventSink?.success(event) }
        }
    }

    private val executor = Executors.newSingleThreadExecutor()
    private val pending = AtomicInteger(0)
    private val cancelled = ConcurrentHashMap.newKeySet<String>()
    private lateinit var notifications: NotificationManagerCompat

    override fun onCreate() {
        super.onCreate()
        notifications = NotificationManagerCompat.from(this)
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Model downloads",
            NotificationManager.IMPORTANCE_LOW
        )
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                val req = Request(
                    taskId = intent.getStringExtra(EXTRA_TASK_ID)!!,
                    url = intent.getStringExtra(EXTRA_URL)!!,
                    path = intent.getStringExtra(EXTRA_PATH)!!,
                    name = intent.getStringExtra(EXTRA_NAME)!!,
                )
                pending.incrementAndGet()
                ServiceCompat.startForeground(
                    this,
                    FOREGROUND_ID,
                    buildNotification(req.name, 0, indeterminate = true, taskId = req.taskId),
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                )
                executor.execute { runRequest(req) }
            }

            ACTION_CANCEL -> {
                intent.getStringExtra(EXTRA_TASK_ID)?.let { cancelled.add(it) }
                if (pending.get() == 0) stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    private fun runRequest(req: Request) {
        try {
            download(req)
        } catch (e: CancelledException) {
            File(req.path + ".part").delete()
            emit(mapOf("taskId" to req.taskId, "status" to "canceled"))
        } catch (e: Exception) {
            emit(mapOf("taskId" to req.taskId, "status" to "failed", "error" to e.message))
            notifyResult(req, "Download failed", req.name)
        } finally {
            cancelled.remove(req.taskId)
            if (pending.decrementAndGet() == 0) {
                ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
    }

    private fun download(req: Request) {
        if (req.taskId in cancelled) throw CancelledException()

        val target = File(req.path)
        val part = File(req.path + ".part")
        target.parentFile?.mkdirs()

        var resumeFrom = if (part.exists()) part.length() else 0L

        val conn = (URL(req.url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 30_000
            readTimeout = 30_000
            instanceFollowRedirects = true
            if (resumeFrom > 0) setRequestProperty("Range", "bytes=$resumeFrom-")
        }

        try {
            val code = conn.responseCode
            if (code == 416) {
                part.delete()
                throw IOException("Partial file invalid, please retry")
            }
            if (code != 200 && code != 206) throw IOException("HTTP $code")

            val resuming = code == 206
            if (!resuming) resumeFrom = 0L

            val contentLength = conn.contentLengthLong
            val total = if (contentLength > 0) contentLength + resumeFrom else -1L

            conn.inputStream.use { input ->
                FileOutputStream(part, resuming).use { out ->
                    val buffer = ByteArray(64 * 1024)
                    var downloaded = resumeFrom
                    var lastUpdate = 0L

                    while (true) {
                        if (req.taskId in cancelled) throw CancelledException()

                        val read = input.read(buffer)
                        if (read == -1) break

                        out.write(buffer, 0, read)
                        downloaded += read

                        val now = System.currentTimeMillis()
                        if (now - lastUpdate >= 500) {
                            lastUpdate = now
                            val progress = if (total > 0) downloaded * 100.0 / total else -1.0
                            onProgress(req, progress)
                        }
                    }
                }
            }

            if (total > 0 && part.length() != total) {
                throw IOException("Incomplete download")
            }

            if (target.exists()) target.delete()
            if (!part.renameTo(target)) throw IOException("Could not move downloaded file")

            emit(
                mapOf(
                    "taskId" to req.taskId,
                    "status" to "complete",
                    "progress" to 100.0,
                    "path" to target.absolutePath,
                )
            )
            notifyResult(req, "Download complete", req.name)
        } finally {
            conn.disconnect()
        }
    }

    private fun onProgress(req: Request, progress: Double) {
        emit(
            mapOf(
                "taskId" to req.taskId,
                "status" to "running",
                "progress" to progress,
            )
        )
        val notification = buildNotification(
            req.name,
            progress.toInt().coerceIn(0, 100),
            indeterminate = progress < 0,
            taskId = req.taskId,
        )
        try {
            notifications.notify(FOREGROUND_ID, notification)
        } catch (_: SecurityException) {
        }
    }

    private fun buildNotification(
        name: String,
        percent: Int,
        indeterminate: Boolean,
        taskId: String,
    ): Notification {
        val cancelIntent = Intent(this, DownloadService::class.java)
            .setAction(ACTION_CANCEL)
            .putExtra(EXTRA_TASK_ID, taskId)

        val cancelPending = PendingIntent.getService(
            this,
            taskId.hashCode(),
            cancelIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle("Downloading $name")
            .setContentText(if (indeterminate) "Starting…" else "$percent%")
            .setContentIntent(openAppPendingIntent())
            .setProgress(100, percent, indeterminate)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Cancel", cancelPending)
            .build()
    }

    private fun notifyResult(req: Request, title: String, text: String) {
        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(openAppPendingIntent())
            .setAutoCancel(true)
            .build()
        try {
            notifications.notify(req.taskId.hashCode(), notification)
        } catch (_: SecurityException) {
        }
    }

    private fun openAppPendingIntent(): PendingIntent {
        val intent = Intent(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .setClassName(packageName, "com.roxum.MainActivity")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)

        return PendingIntent.getActivity(
            this,
            REQUEST_OPEN_APP,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    override fun onDestroy() {
        executor.shutdown()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}