/// The app's state belongs to whoever is signed in: when a different account
/// signs in, this device's data is switched over (LocalStore.useAccount) and
/// every provider starts again, so nothing of the last account's stays on
/// screen or in memory.
library;

import 'package:flutter/material.dart';

class AccountScope extends StatefulWidget {
  const AccountScope({
    super.key,
    required this.loaded,
    required this.account,
    required this.changes,
    required this.prepare,
    required this.failed,
    required this.builder,
  });

  /// Whose data the app starts with; null if no one was signed in.
  final String? loaded;

  /// Who's signed in now, or null.
  final String? Function() account;

  /// Fires when who's signed in changes.
  final Listenable changes;

  /// Switch this device's data to an account. Runs once the last account's
  /// app is taken down, before the next one's reads anything.
  final Future<void> Function(String account) prepare;

  /// A switch to [account] failed: the device's data has been switched back,
  /// where it could be, and the last account's app comes back. This should
  /// record why and sign [account] out, so it never sees the last one's data.
  final Future<void> Function(String account, Object error, StackTrace stack)
  failed;

  /// The app for an account (null: no one yet), built again from scratch for
  /// each account.
  final Widget Function(String? account) builder;

  @override
  State<AccountScope> createState() => _AccountScopeState();
}

class _AccountScopeState extends State<AccountScope> {
  late String? _loaded = widget.loaded;
  var _switching = false;

  @override
  void initState() {
    super.initState();
    widget.changes.addListener(_changed);
  }

  @override
  void dispose() {
    widget.changes.removeListener(_changed);
    super.dispose();
  }

  /// Signing out keeps everything as it is (the sign-in screen shows); only
  /// someone else signing in switches.
  Future<void> _changed() async {
    final now = widget.account();
    if (now == null || now == _loaded || _switching) return;
    setState(() => _switching = true);
    await WidgetsBinding.instance.endOfFrame; // the last app taken down
    try {
      await widget.prepare(now);
    } catch (e, s) {
      final last = _loaded;
      if (last != null) {
        try {
          await widget.prepare(last);
        } catch (_) {} // finished at the next start, which runs it again
      }
      await widget.failed(now, e, s);
      if (mounted) setState(() => _switching = false);
      return;
    }
    if (!mounted) return;
    setState(() {
      _loaded = now;
      _switching = false;
    });
    await _changed(); // in case it changed again meanwhile
  }

  @override
  Widget build(BuildContext context) => _switching
      ? const MaterialApp(
          home: Scaffold(body: Center(child: CircularProgressIndicator())),
        )
      : KeyedSubtree(key: ValueKey(_loaded), child: widget.builder(_loaded));
}
