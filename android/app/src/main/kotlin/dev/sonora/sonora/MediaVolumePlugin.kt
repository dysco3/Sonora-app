package dev.sonora.sonora

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioManager
import android.os.Build
import android.widget.Toast
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/** Application-scoped: volume changes still reach playback with the UI closed. */
class MediaVolumePlugin : FlutterPlugin, EventChannel.StreamHandler {
    private lateinit var context: Context
    private lateinit var audio: AudioManager
    private lateinit var methods: MethodChannel
    private lateinit var events: EventChannel
    private var sink: EventChannel.EventSink? = null
    private var receiver: BroadcastReceiver? = null
    private var lastVolume: Int? = null
    private var mutedNotice: Toast? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        methods = MethodChannel(binding.binaryMessenger, "dev.sonora/media_volume")
        methods.setMethodCallHandler { call, result ->
            if (call.method == "showMutedNotice") {
                try {
                    mutedNotice?.cancel()
                    mutedNotice = Toast.makeText(context, "현재 음소거 중입니다", Toast.LENGTH_SHORT)
                        .also { it.show() }
                    result.success(null)
                } catch (error: Exception) {
                    result.error("notice_unavailable", error.message, null)
                }
            } else if (call.method != "get") result.notImplemented()
            else try {
                result.success(audio.getStreamVolume(AudioManager.STREAM_MUSIC))
            } catch (error: Exception) {
                result.error("volume_unavailable", error.message, null)
            }
        }
        events = EventChannel(binding.binaryMessenger, "dev.sonora/media_volume_changes")
        events.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, eventSink: EventChannel.EventSink) {
        onCancel(null)
        sink = eventSink
        val listener = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action != "android.media.VOLUME_CHANGED_ACTION") return
                val stream = intent.getIntExtra("android.media.EXTRA_VOLUME_STREAM_TYPE", -1)
                val alias = intent.getIntExtra("android.media.EXTRA_VOLUME_STREAM_TYPE_ALIAS", -1)
                if (stream == AudioManager.STREAM_MUSIC || alias == AudioManager.STREAM_MUSIC) {
                    publishVolume()
                }
            }
        }
        try {
            val filter = IntentFilter("android.media.VOLUME_CHANGED_ACTION")
            if (Build.VERSION.SDK_INT >= 33) {
                context.registerReceiver(listener, filter, Context.RECEIVER_EXPORTED)
            } else {
                context.registerReceiver(listener, filter)
            }
            receiver = listener
            publishVolume()
        } catch (error: Exception) {
            onCancel(null)
            eventSink.error("volume_unavailable", error.message, null)
        }
    }

    private fun publishVolume() {
        // Re-read AudioManager rather than trusting values sent in a broadcast.
        val volume = try { audio.getStreamVolume(AudioManager.STREAM_MUSIC) }
            catch (_: Exception) { return }
        if (volume != lastVolume) {
            lastVolume = volume
            sink?.success(volume)
        }
    }

    override fun onCancel(arguments: Any?) {
        receiver?.let { context.unregisterReceiver(it) }
        receiver = null
        sink = null
        lastVolume = null
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        onCancel(null)
        mutedNotice?.cancel()
        mutedNotice = null
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
    }
}
