import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'router.dart';
import 'timer/keep_alive.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  initKeepAlive();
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
