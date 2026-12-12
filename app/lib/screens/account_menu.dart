import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../activities/health_connect.dart';
import '../api/api_client.dart';
import '../auth/auth.dart';
import '../config.dart';
import '../progress/progress.dart';
import '../providers.dart';
import '../theme_mode.dart';

/// Who's signed in, the theme, units, timer settings, Health Connect, and
/// signing out, at the top right of every tab, with the build number at the
/// bottom. Dev builds have no sign-in.
class AccountMenu extends ConsumerWidget {
  const AccountMenu({super.key});

  static const _signOut = 'sign-out';
  static const _timers = 'timers';
  static const _weights = 'weights';
  static const _bands = 'bands';
  static const _healthConnect = 'health-connect';
  static const _errors = 'errors';

  /// Save the account's weight unit, on every device: weights are shown in
  /// it, and new ones start in it. Each weight keeps the unit it was
  /// entered in underneath.
  Future<void> _setUnit(
    BuildContext context,
    WidgetRef ref,
    String unit,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(apiClientProvider).patch('/me', {
        if (unit == 'mi' || unit == 'km')
          'default_distance_unit': unit
        else
          'default_weight_unit': unit,
      });
      ref
        ..invalidate(meProvider)
        ..invalidate(progressProvider)
        ..invalidate(exerciseProgressProvider);
    } on ApiException catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.statusCode == 0
                ? 'No signal: change units once you\'re online.'
                : e.message,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final email = ref.watch(signedInEmailProvider);
    final mode = ref.watch(themeModeProvider);
    final me = ref.watch(meProvider).value;
    final unit = me?['default_weight_unit'] as String?;
    final distance = me?['default_distance_unit'] as String?;
    final hc = ref.watch(healthConnectProvider);
    final connected = ref.watch(healthConnectConnectedProvider).value ?? false;
    return PopupMenuButton<String>(
      tooltip: email == null ? 'Settings' : 'Account',
      icon: Icon(
        email == null ? Icons.settings_outlined : Icons.account_circle_outlined,
      ),
      onSelected: (value) => switch (value) {
        _signOut => signOut(),
        _timers => context.push('/workouts/timers'),
        _weights => context.push('/workouts/weights'),
        _bands => context.push('/bands'),
        _errors => context.push('/errors'),
        'lb' || 'kg' || 'mi' || 'km' => _setUnit(context, ref, value),
        _healthConnect => connectHealthConnect(context, ref),
        _ =>
          ref
              .read(themeModeProvider.notifier)
              .set(ThemeMode.values.byName(value)),
      },
      itemBuilder: (context) => [
        if (email != null) ...[
          PopupMenuItem(enabled: false, child: Text('Signed in as $email')),
          const PopupMenuDivider(),
        ],
        const PopupMenuItem(enabled: false, child: Text('Theme')),
        for (final (option, label) in [
          (ThemeMode.system, 'System'),
          (ThemeMode.light, 'Light'),
          (ThemeMode.dark, 'Dark'),
        ])
          CheckedPopupMenuItem(
            value: option.name,
            checked: mode == option,
            child: Text(label),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(enabled: false, child: Text('Weight units')),
        for (final (option, label) in [
          ('lb', 'Pounds (lb)'),
          ('kg', 'Kilograms (kg)'),
        ])
          CheckedPopupMenuItem(
            value: option,
            checked: unit == option,
            child: Text(label),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(enabled: false, child: Text('Distance units')),
        for (final (option, label) in [
          ('mi', 'Miles (mi)'),
          ('km', 'Kilometres (km)'),
        ])
          CheckedPopupMenuItem(
            value: option,
            checked: distance == option,
            child: Text(label),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(value: _timers, child: Text('Timer settings')),
        const PopupMenuItem(value: _weights, child: Text('Bars and plates')),
        const PopupMenuItem(value: _bands, child: Text('Bands')),
        if (hc.supported)
          CheckedPopupMenuItem(
            value: _healthConnect,
            checked: connected,
            child: Text(
              connected ? 'Health Connect connected' : 'Connect Health Connect',
            ),
          ),
        const PopupMenuItem(value: _errors, child: Text('Error log')),
        if (email != null) ...[
          const PopupMenuDivider(),
          const PopupMenuItem(value: _signOut, child: Text('Sign out')),
        ],
        const PopupMenuDivider(),
        PopupMenuItem(enabled: false, child: Text(Config.buildLabel)),
      ],
    );
  }
}
