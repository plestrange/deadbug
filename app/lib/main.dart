import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth/auth.dart';
import 'router.dart';
import 'timer/keep_alive.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  initKeepAlive();
  await initAuth();
  runApp(const ProviderScope(child: DeadBugApp()));
}

class DeadBugApp extends StatelessWidget {
  const DeadBugApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF2E7D6B);
    return MaterialApp.router(
      title: 'Dead Bug',
      routerConfig: router,
      theme: ThemeData(colorSchemeSeed: seed),
      darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark),
    );
  }
}
