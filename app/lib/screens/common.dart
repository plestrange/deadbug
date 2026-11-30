import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/exercise.dart';

/// Shows a loading spinner, an error with a retry button, or the data. Data
/// stays on screen while it reloads.
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody({
    super.key,
    required this.value,
    required this.onRetry,
    required this.builder,
  });

  final AsyncValue<T> value;
  final VoidCallback onRetry;
  final Widget Function(T data) builder;

  @override
  Widget build(BuildContext context) => switch (value) {
    AsyncError(:final error) => Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$error', textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.tonal(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    ),
    _ when value.hasValue => builder(value.requireValue),
    _ => const Center(child: CircularProgressIndicator()),
  };
}

/// Whose exercise this is: "Mine", or the library the built-in ones come from.
class SourceBadge extends StatelessWidget {
  const SourceBadge(this.exercise, {super.key});

  final Exercise exercise;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Text(
        exercise.custom ? 'Mine' : builtInSource,
        style: text.labelSmall?.copyWith(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Passes on the keyboard's height only while a text box has focus.
///
/// Android sometimes reports a keyboard that isn't there, or never reports it
/// closing, and every page then shrinks to make room for it, leaving a blank
/// band at the bottom (seen 2026-11-18 on Workouts). A keyboard can only be
/// up while you're typing, so with nothing focused the report is ignored.
class KeyboardOnlyWhileTyping extends StatefulWidget {
  const KeyboardOnlyWhileTyping({super.key, required this.child});

  final Widget child;

  @override
  State<KeyboardOnlyWhileTyping> createState() =>
      _KeyboardOnlyWhileTypingState();
}

class _KeyboardOnlyWhileTypingState extends State<KeyboardOnlyWhileTyping> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_focusChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focusChanged);
    super.dispose();
  }

  void _focusChanged() {
    if (mounted) setState(() {});
  }

  static bool get _typing =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>() !=
      null;

  @override
  Widget build(BuildContext context) => _typing
      ? widget.child
      : MediaQuery.removeViewInsets(
          context: context,
          removeBottom: true,
          child: widget.child,
        );
}
