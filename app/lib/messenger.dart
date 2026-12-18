import 'package:flutter/material.dart';

/// The app's messages at the bottom of the screen, for ones that don't belong
/// to any one screen (e.g. an upload that went wrong after leaving it).
final appMessenger = GlobalKey<ScaffoldMessengerState>();

/// Show [text] at the bottom of the screen once the app's messenger is there:
/// at startup, or while a stand-in screen shows, it isn't yet. Given up on
/// after [wait].
void showWhenReady(
  String text, {
  GlobalKey<ScaffoldMessengerState>? messenger,
  Duration wait = const Duration(seconds: 30),
  DateTime? until,
}) {
  final key = messenger ?? appMessenger;
  final end = until ?? DateTime.now().add(wait);
  final state = key.currentState;
  if (state != null) {
    state.showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 10)),
    );
    return;
  }
  if (DateTime.now().isAfter(end)) return;
  WidgetsBinding.instance
    ..addPostFrameCallback(
      (_) => showWhenReady(text, messenger: key, until: end),
    )
    ..scheduleFrame();
}
