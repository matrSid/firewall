package com.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel

class MainActivity: FlutterActivity() {
    private val NOTIF_CHANNEL = "ai_firewall/notifications"
    private var receiver: BroadcastReceiver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIF_CHANNEL).setStreamHandler(
            object: EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    receiver = object: BroadcastReceiver() {
                        override fun onReceive(context: Context?, intent: Intent?) {
                            val title = intent?.getStringExtra("title") ?: ""
                            val text = intent?.getStringExtra("text") ?: ""
                            val pkg = intent?.getStringExtra("package") ?: ""
                            val map: Map<String, String> = mapOf("title" to title, "text" to text, "package" to pkg)
                            events?.success(map)
                        }
                    }
                    registerReceiver(receiver, IntentFilter("ai_firewall.NOTIFICATION_LISTENER"))
                }

                override fun onCancel(arguments: Any?) {
                    receiver?.let { unregisterReceiver(it) }
                    receiver = null
                }
            }
        )
    }
}
