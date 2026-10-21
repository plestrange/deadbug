/// Light, dark, or following the system: a choice kept on each device.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = 'theme_mode';

/// The saved choice; following the system if there isn't one. Read before the
/// app starts, so it doesn't open in the wrong theme first.
Future<ThemeMode> loadThemeMode([SharedPreferencesAsync? prefs]) async {
  try {
    final name = await (prefs ?? SharedPreferencesAsync()).getString(_key);
    return ThemeMode.values.asNameMap()[name] ?? ThemeMode.system;
  } catch (_) {
    return ThemeMode.system; // storage unavailable, e.g. a private window
  }
}

class ThemeModeSetting extends Notifier<ThemeMode> {
  ThemeModeSetting([this._initial = ThemeMode.system, this._prefs]);

  final ThemeMode _initial;
  final SharedPreferencesAsync? _prefs;

  @override
  ThemeMode build() => _initial;

  Future<void> set(ThemeMode mode) async {
    state = mode;
    try {
      await (_prefs ?? SharedPreferencesAsync()).setString(_key, mode.name);
    } catch (_) {
      // Still applies until the app closes.
    }
  }
}

final themeModeProvider = NotifierProvider<ThemeModeSetting, ThemeMode>(
  ThemeModeSetting.new,
);
