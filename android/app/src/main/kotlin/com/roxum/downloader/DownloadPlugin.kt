package com.roxum.downloader

import android.content.Context
import android.content.Intent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

object DownloadPlugin {

    fun register(engine: FlutterEngine, context: Context) {
        val messenger = engine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "roxum/downloader").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val args = call.arguments as Map<*, *>
                    val intent = Intent(context, DownloadService::class.java)
                        .setAction(DownloadService.ACTION_START)
                        .putExtra(DownloadService.EXTRA_TASK_ID, args["taskId"] as String)
                        .putExtra(DownloadService.EXTRA_URL, args["url"] as String)
                        .putExtra(DownloadService.EXTRA_PATH, args["path"] as String)
                        .putExtra(DownloadService.EXTRA_NAME, args["name"] as String)
                    context.startForegroundService(intent)
                    result.success(null)
                }

                "cancel" -> {
                    val args = call.arguments as Map<*, *>
                    val intent = Intent(context, DownloadService::class.java)
                        .setAction(DownloadService.ACTION_CANCEL)
                        .putExtra(DownloadService.EXTRA_TASK_ID, args["taskId"] as String)
                    context.startService(intent)
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }

        EventChannel(messenger, "roxum/downloader/events").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    DownloadService.eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    DownloadService.eventSink = null
                }
            }
        )
    }
}