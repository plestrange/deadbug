package com.plestrange.deadbug

import android.content.Intent
import android.os.Build
import androidx.health.connect.client.PermissionController
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

class MainActivity : FlutterActivity() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val healthConnect by lazy { HealthConnectReader(this) }

    /** Waiting for the Health Connect permission prompt to answer. */
    private var asking: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "deadbug/health_connect")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> result.success(healthConnect.status())
                    "hasPermissions" -> run(result) { healthConnect.hasPermissions() }
                    "requestPermissions" -> requestPermissions(result)
                    "read" -> run(result) {
                        val since = call.argument<Number>("since")!!.toLong()
                        healthConnect.read(Instant.ofEpochMilli(since))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun run(result: MethodChannel.Result, block: suspend () -> Any) {
        scope.launch {
            try {
                result.success(block())
            } catch (e: Exception) {
                result.error("health_connect", e.toString(), null)
            }
        }
    }

    private fun requestPermissions(result: MethodChannel.Result) {
        if (asking != null) {
            result.error("busy", "Already asking", null)
            return
        }
        asking = result
        val permissions = HealthConnectReader.permissions
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            // Android 14+: health permissions are ordinary runtime permissions.
            requestPermissions(permissions.toTypedArray(), REQUEST_HEALTH)
        } else {
            val intent = PermissionController.createRequestPermissionResultContract()
                .createIntent(this, permissions)
            startActivityForResult(intent, REQUEST_HEALTH)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_HEALTH) answer()
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_HEALTH) answer()
    }

    /** Whether everything needed was allowed, however the prompt went. */
    private fun answer() {
        val result = asking ?: return
        asking = null
        run(result) { healthConnect.hasPermissions() }
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    companion object {
        private const val REQUEST_HEALTH = 7101
    }
}
