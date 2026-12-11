import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../providers.dart';
import '../screens/common.dart';
import '../sessions/number_row.dart';
import 'weights.dart';

/// Your gym's bars and plates, and where dumbbell steps change. Each change
/// saves right away.
class WeightSettingsScreen extends ConsumerStatefulWidget {
  const WeightSettingsScreen({super.key});

  @override
  ConsumerState<WeightSettingsScreen> createState() =>
      _WeightSettingsScreenState();
}

class _WeightSettingsScreenState extends ConsumerState<WeightSettingsScreen> {
  /// A change sent but not yet answered, shown straight away.
  WeightSettings? _pending;

  void _snack(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _save(WeightSettings settings) async {
    setState(() => _pending = settings);
    try {
      await ref.read(apiClientProvider).patch('/me', {
        'weight_settings': settings.toJson(),
      });
      ref.invalidate(meProvider);
      try {
        await ref.read(meProvider.future); // keep showing the new value
      } catch (_) {
        // Saved; the screen offers a retry for loading it back.
      }
    } on ApiException catch (e) {
      if (mounted) {
        _snack(
          e.statusCode == 0
              ? 'No signal: change weights once you\'re online.'
              : e.message,
        );
      }
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  Future<void> _add(String label, void Function(double) add) => typeNumber(
    context,
    label: label,
    value: null,
    format: plainNumber,
    decimals: true,
    onChanged: (n) {
      if (n == null) return;
      n > 0 && n <= 1000 ? add(n) : _snack('Enter a weight up to 1000 lb');
    },
  );

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Bars and plates')),
      body: AsyncBody(
        value: me,
        onRetry: () => ref.invalidate(meProvider),
        builder: (me) {
          final saved = me['weight_settings'] as Map<String, dynamic>?;
          return _body(
            _pending ??
                (saved == null
                    ? const WeightSettings()
                    : WeightSettings.fromJson(saved)),
          );
        },
      ),
    );
  }

  Widget _body(WeightSettings s) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodyMedium?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final busy = _pending != null;
    List<double> down(Iterable<double> list) =>
        {...list}.toList()..sort((a, b) => b.compareTo(a));

    Widget weights(
      String title,
      String about,
      List<double> list,
      void Function(List<double>) save, {
      required String add,
      required List<double> Function(double) adding,
      ValueChanged<double>? onTap,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: text.titleMedium),
          Text(about, style: muted),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final w in list)
                InputChip(
                  label: Text('${plainNumber(w)} lb'),
                  selected: onTap != null && w == list.first,
                  showCheckmark: true,
                  onSelected: onTap == null || busy ? null : (_) => onTap(w),
                  // Always at least one.
                  onDeleted: list.length == 1 || busy
                      ? null
                      : () => save([
                          for (final o in list)
                            if (o != w) o,
                        ]),
                ),
              ActionChip(
                avatar: const Icon(Icons.add, size: 18),
                label: Text(add),
                onPressed: busy
                    ? null
                    : () => _add(add, (n) => save(adding(n))),
              ),
            ],
          ),
        ],
      ),
    );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Text(
            'Barbell lifts show the plates to load under their weight.',
            style: muted,
          ),
        ),
        weights(
          'Bars',
          'Tap the one lifts should start with.',
          s.bars,
          (bars) => _save(s.copyWith(bars: bars)),
          add: 'Add a bar',
          adding: (n) => {...s.bars, n}.toList(),
          onTap: (bar) => _save(s.copyWith(bars: {bar, ...s.bars}.toList())),
        ),
        weights(
          'Plates',
          'The sizes your gym has.',
          s.plates,
          (plates) => _save(s.copyWith(plates: plates)),
          add: 'Add a plate',
          adding: (n) => down([...s.plates, n]),
        ),
        Text('Dumbbells', style: text.titleMedium),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Go up by 2.5 lb until'),
          subtitle: const Text('Then by 5 lb'),
          trailing: DropdownButton<double>(
            value: s.dumbbellSwitch,
            onChanged: busy
                ? null
                : (v) {
                    if (v != null) _save(s.copyWith(dumbbellSwitch: v));
                  },
            items: [
              for (final v in down([
                10,
                15,
                20,
                25,
                30,
                35,
                40,
                50,
                s.dumbbellSwitch,
              ]).reversed)
                DropdownMenuItem(value: v, child: Text('${plainNumber(v)} lb')),
            ],
          ),
        ),
      ],
    );
  }
}
