package com.plestrange.deadbug

import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.health.connect.client.PermissionController
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel

class MainActivity : FlutterActivity() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val healthConnect by lazy { HealthConnectReader(this) }
    private lateinit var channel: HealthConnectChannel

    /** Waiting for the Health Connect permission prompt to answer. */
    private var asking: MethodChannel.Result? = null

    /** Where a tapped notification wants to go, until Dart takes it. */
    private var route: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) route = intent.getStringExtra(ImportNotifications.ROUTE)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        intent.getStringExtra(ImportNotifications.ROUTE)?.let {
            route = it
            // The app may already be on screen (tapped from the shade), with no resume
            // to make Dart look: tell it to take the route now.
            if (::channel.isInitialized) channel.tell("routeTapped")
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        FirebaseSetup.register(this, flutterEngine)
        channel = HealthConnectChannel(this, scope) { call, result ->
            when (call.method) {
                "requestPermissions" -> requestPermissions(result)
                "takeRoute" -> {
                    result.success(route)
                    route = null
                }
                else -> return@HealthConnectChannel false
            }
            true
        }
        channel.register(flutterEngine)
        PlanReminders.register(this, flutterEngine)
    }

    private fun requestPermissions(result: MethodChannel.Result) {
        if (asking != null) {
            result.error("busy", "Already asking", null)
            return
        }
        asking = result
        val permissions = healthConnect.permissionsToRequest()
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
        channel.run(result) { healthConnect.hasPermissions() }
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    companion object {
        private const val REQUEST_HEALTH = 7101
    }
}
