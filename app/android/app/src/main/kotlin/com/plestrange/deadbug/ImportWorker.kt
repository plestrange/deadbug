package com.plestrange.deadbug

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Imports new runs and rides every 15 minutes (Android's shortest), with the app closed.
 * It runs `backgroundImport` in main.dart on a Flutter engine of its own, so the import
 * is the same Dart code as when the app opens; that posts a notification for anything
 * new once the API has it.
 */
class ImportWorker(context: Context, params: WorkerParameters) :
    CoroutineWorker(context, params) {

    override suspend fun doWork(): Result {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
        val finished = CompletableDeferred<Unit>()
        val engine = withContext(Dispatchers.Main) {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationComplete(applicationContext, null)
            FlutterEngine(applicationContext).also { engine ->
                FirebaseSetup.register(applicationContext, engine)
                HealthConnectChannel(applicationContext, scope).register(engine)
                // To hand over the latest plan for the morning reminder.
                PlanReminders.register(applicationContext, engine)
                MethodChannel(engine.dartExecutor.binaryMessenger, "deadbug/background")
                    .setMethodCallHandler { _, result ->
                        result.success(null)
                        finished.complete(Unit)
                    }
                engine.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "backgroundImport")
                )
            }
        }
        try {
            // No signal can leave a request hanging; the next run picks up from here.
            withTimeoutOrNull(TimeUnit.MINUTES.toMillis(5)) { finished.await() }
        } finally {
            withContext(Dispatchers.Main) {
                scope.cancel()
                engine.destroy()
            }
        }
        return Result.success()
    }

    companion object {
        private const val NAME = "health-connect-import"

        /** Start the 15-minute import, or stop it without background access. */
        fun schedule(context: Context, on: Boolean) {
            val work = WorkManager.getInstance(context)
            if (!on) {
                work.cancelUniqueWork(NAME)
                return
            }
            val request = PeriodicWorkRequestBuilder<ImportWorker>(15, TimeUnit.MINUTES)
                .setConstraints(
                    Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()
                )
                .build()
            work.enqueueUniquePeriodicWork(NAME, ExistingPeriodicWorkPolicy.KEEP, request)
        }
    }
}
