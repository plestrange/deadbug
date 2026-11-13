import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'activities/health_connect.dart';
import 'api/api_client.dart';
import 'auth/auth.dart';
import 'history/history.dart' show historyProvider;
import 'router.dart';
import 'theme.dart';
import 'theme_mode.dart';
import 'timer/keep_alive.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  initKeepAlive();
  await initAuth();
  final themeMode = await loadThemeMode();
  runApp(
    ProviderScope(
      overrides: [
        themeModeProvider.overrideWith(() => ThemeModeSetting(themeMode)),
      ],
      child: const DeadBugApp(),
    ),
  );
}

class DeadBugApp extends ConsumerStatefulWidget {
  const DeadBugApp({super.key});

  @override
  ConsumerState<DeadBugApp> createState() => _DeadBugAppState();
}

class _DeadBugAppState extends ConsumerState<DeadBugApp> {
  late final _lifecycle = AppLifecycleListener(onResume: _import);

  @override
  void initState() {
    super.initState();
    _lifecycle; // start listening
    _import();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// New runs and rides from Health Connect, whenever the app opens.
  Future<void> _import() async {
    final n = await tryImportActivities(
      ref.read(apiClientProvider),
      ref.read(healthConnectProvider),
    );
    if (n > 0 && mounted) ref.invalidate(historyProvider);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Dead Bug',
      routerConfig: router,
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      themeMode: ref.watch(themeModeProvider),
    );
  }
}
