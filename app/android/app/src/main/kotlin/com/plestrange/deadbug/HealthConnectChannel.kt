package com.plestrange.deadbug

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/**
 * The "deadbug/health_connect" channel: the calls that work with or without the app on
 * screen. MainActivity adds the ones that need it (the permission prompt), and
 * ImportWorker uses this as is for the import every 15 minutes.
 */
class HealthConnectChannel(
    private val context: Context,
    private val scope: CoroutineScope,
    private val extra: (MethodCall, MethodChannel.Result) -> Boolean = { _, _ -> false },
) {
    private val reader = HealthConnectReader(context)
    private var channel: MethodChannel? = null

    /** Tell the Dart side something happened, e.g. "routeTapped". */
    fun tell(method: String) {
        channel?.invokeMethod(method, null)
    }

    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, NAME)
            .also { channel = it }
            .setMethodCallHandler { call, result ->
                if (extra(call, result)) return@setMethodCallHandler
                when (call.method) {
                    "status" -> result.success(reader.status())
                    "hasPermissions" -> run(result) { reader.hasPermissions() }
                    "backgroundStatus" -> run(result) { reader.backgroundStatus() }
                    "read" -> run(result) {
                        val since = call.argument<Number>("since")!!.toLong()
                        reader.read(Instant.ofEpochMilli(since))
                    }
                    "scheduleBackground" -> run(result) {
                        ImportWorker.schedule(context, reader.backgroundStatus() == "on")
                        true
                    }
                    "notifyImported" -> {
                        @Suppress("UNCHECKED_CAST")
                        ImportNotifications.post(
                            context,
                            call.arguments as List<Map<String, String>>,
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    fun run(result: MethodChannel.Result, block: suspend () -> Any) {
        scope.launch {
            try {
                result.success(block())
            } catch (e: Exception) {
                result.error("health_connect", e.toString(), null)
            }
        }
    }

    companion object {
        const val NAME = "deadbug/health_connect"
    }
}
