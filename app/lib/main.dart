import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'account_scope.dart';
import 'activities/health_connect.dart';
import 'api/api_client.dart';
import 'auth/auth.dart';
import 'config.dart';
import 'errors/error_log.dart';
import 'errors/error_upload.dart';
import 'history/history.dart' show checkToday, historyProvider;
import 'messenger.dart';
import 'plan/reminders.dart' show refreshReminders;
import 'router.dart';
import 'sessions/local_store.dart';
import 'sessions/session_repository.dart';
import 'theme.dart';
import 'theme_mode.dart';
import 'timer/keep_alive.dart';
import 'web/update_check.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installErrorLog(errorLog);
  errorLog.opened();
  initKeepAlive();
  await initAuth();
  var account = signedInAccount;
  if (account != null) {
    try {
      await LocalStore().useAccount(account);
    } catch (e, s) {
      await _switchFailed(account, e, s);
      account = null;
    }
  }
  var themeMode = await loadThemeMode();
  // Once, not per account: the router outlives each account's app.
  watchRoute(
    errorLog,
    router.routerDelegate,
    () => router.routerDelegate.currentConfiguration.uri.toString(),
  );
  runApp(
    AccountScope(
      loaded: account,
      account: () => signedInAccount,
      changes: authChanges,
      prepare: (account) async {
        await repositoriesClosed();
        await LocalStore().useAccount(account);
        themeMode = await loadThemeMode(); // as changed since it opened
      },
      failed: _switchFailed,
      builder: (account) => ProviderScope(
        overrides: [
          accountProvider.overrideWithValue(account),
          themeModeProvider.overrideWith(() => ThemeModeSetting(themeMode)),
        ],
        child: const DeadBugApp(),
      ),
    ),
  );
}

/// This device's data couldn't be made [account]'s: sign it out rather than
/// show it another account's, and say why in the Error log.
Future<void> _switchFailed(
  String account,
  Object error,
  StackTrace stack,
) async {
  await errorLog.record(
    'async',
    'Switching this device to another account failed: $error',
    stack,
  );
  if (Config.usesFirebase) {
    try {
      await signOut();
    } catch (_) {}
  }
  appMessenger.currentState?.showSnackBar(
    const SnackBar(
      content: Text(
        "Couldn't switch this device to that account, so it's signed out. "
        'Try signing in again.',
      ),
    ),
  );
}

/// The import every 15 minutes with the app closed: ImportWorker.kt runs
/// this on a Flutter engine of its own, and waits for "done".
@pragma('vm:entry-point')
Future<void> backgroundImport() async {
  WidgetsFlutterBinding.ensureInitialized();
  await backgroundImportWith(
    signIn: () => initAuth(background: true),
    signedIn: () => signedIn,
    import: () => tryImportActivities(
      ApiClient(idToken: Config.usesFirebase ? idToken : null),
      const HealthConnect(),
    ),
    reminders: () async {
      final container = ProviderContainer();
      try {
        await refreshReminders(container);
      } finally {
        container.dispose();
      }
    },
    done: () => const MethodChannel('deadbug/background').invokeMethod('done'),
  );
}

class DeadBugApp extends ConsumerStatefulWidget {
  const DeadBugApp({super.key});

  @override
  ConsumerState<DeadBugApp> createState() => _DeadBugAppState();
}

class _DeadBugAppState extends ConsumerState<DeadBugApp> {
  late final _lifecycle = AppLifecycleListener(
    onResume: () {
      checkToday(ref);
      // A workout may have been started or carried on on another device.
      ref.read(sessionRepositoryProvider).pull(force: true).then((changed) {
        if (changed) ref.invalidate(unfinishedSessionsProvider);
      });
      _import();
      uploadErrors(ref.read(apiClientProvider), errorLog);
      _checkForUpdate();
    },
  );

  /// The newer build already offered, so it's offered once.
  String? _offeredBuild;

  /// On the web, a tab left open: offer to reload once a newer build is out.
  Future<void> _checkForUpdate() async {
    if (!kIsWeb) return;
    final client = http.Client();
    final build = await newerBuild(
      client,
      Config.appBuild,
    ).whenComplete(client.close);
    if (build == null || build == _offeredBuild || !mounted) return;
    _offeredBuild = build;
    // A banner, not a snackbar: it stays up without holding back the
    // snackbars (save errors and the like) queued behind it.
    final messenger = appMessenger.currentState;
    messenger?.showMaterialBanner(
      MaterialBanner(
        content: const Text('A new version of Dead Bug is ready.'),
        actions: [
          TextButton(
            onPressed: messenger.hideCurrentMaterialBanner,
            child: const Text('Later'),
          ),
          const TextButton(onPressed: reloadPage, child: Text('Reload')),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _lifecycle; // start listening
    _heartbeat = errorLog.heartbeat();
    _uploads = uploadErrorsEvery(() => ref.read(apiClientProvider), errorLog);
    final hc = ref.read(healthConnectProvider);
    hc.onRouteTapped(
      () => followNotification(
        hc,
        router.go,
      ).catchError((Object e) => debugPrint('Health Connect unavailable: $e')),
    );
    _import();
  }

  late final Timer _heartbeat;
  late final Timer _uploads;

  @override
  void dispose() {
    _heartbeat.cancel();
    _uploads.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  /// New runs and rides from Health Connect, whenever the app opens. Also
  /// where a tapped "Run imported" notification goes.
  Future<void> _import() async {
    final hc = ref.read(healthConnectProvider);
    try {
      await followNotification(hc, router.go);
      await hc.scheduleBackground(); // keeps it going after an update
    } catch (e) {
      debugPrint('Health Connect unavailable: $e');
    }
    final n = await tryImportActivities(ref.read(apiClientProvider), hc);
    if (n > 0 && mounted) ref.invalidate(historyProvider);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Dead Bug',
      scaffoldMessengerKey: appMessenger,
      routerConfig: router,
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      themeMode: ref.watch(themeModeProvider),
    );
  }
}
