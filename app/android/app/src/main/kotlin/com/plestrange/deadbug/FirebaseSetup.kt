package com.plestrange.deadbug

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Makes Firebase's default app, once per process, before Dart's Firebase.initializeApp.
 *
 * The app's engine and ImportWorker's run in one process. Each has its own Dart side,
 * and FlutterFire's initializeApp first asks which apps exist, then makes the default
 * one if none does. When both engines start together, both see none, both make it,
 * and the loser fails with "FirebaseApp name [DEFAULT] already exists!". That happened
 * in main() before the first screen, so the app hung on launch. Making it here, under
 * one lock for the process, means Dart always finds it already there.
 */
object FirebaseSetup {
    private val lock = Any()
    private val worker = Executors.newSingleThreadExecutor()

    /**
     * Run [create] unless [exists] says it's done, one caller at a time across threads.
     * Returns whether this call made it. ([register]'s calls already run one at a time
     * on [worker]; the lock keeps that true if one is ever made from elsewhere.)
     */
    fun once(exists: () -> Boolean, create: () -> Unit): Boolean =
        synchronized(lock) {
            if (exists()) return false
            create()
            true
        }

    /**
     * The "deadbug/firebase" channel: ensureDefaultApp(apiKey, appId, projectId, senderId,
     * storageBucket, databaseUrl), from Config.firebaseOptions in auth.dart. Dart's
     * Firebase.initializeApp then takes this app as its own only if the API key, storage
     * bucket and database URL match, so all three come from Dart.
     */
    fun register(context: Context, engine: FlutterEngine) {
        val app = context.applicationContext
        val main = Handler(Looper.getMainLooper())
        MethodChannel(engine.dartExecutor.binaryMessenger, "deadbug/firebase")
            .setMethodCallHandler { call, result ->
                if (call.method != "ensureDefaultApp") return@setMethodCallHandler result.notImplemented()
                val options = FirebaseOptions.Builder()
                    .setApiKey(call.argument<String>("apiKey")!!)
                    .setApplicationId(call.argument<String>("appId")!!)
                    .setProjectId(call.argument<String>("projectId"))
                    .setGcmSenderId(call.argument<String>("senderId"))
                    .setStorageBucket(call.argument<String>("storageBucket"))
                    .setDatabaseUrl(call.argument<String>("databaseUrl"))
                    .build()
                // Off the main thread, as FlutterFire does it.
                worker.execute {
                    try {
                        once(
                            exists = {
                                FirebaseApp.getApps(app)
                                    .any { it.name == FirebaseApp.DEFAULT_APP_NAME }
                            },
                            create = { FirebaseApp.initializeApp(app, options) },
                        )
                        main.post { result.success(null) }
                    } catch (e: Exception) {
                        main.post { result.error("firebase", e.toString(), null) }
                    }
                }
            }
    }
}
