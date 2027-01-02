import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../activities/activity.dart' show formatDistance;
import '../providers.dart';
import '../screens/common.dart';
import 'loop.dart';
import 'loop_map.dart';

/// Your loops, each with its map.
class LoopsScreen extends ConsumerWidget {
  const LoopsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loops = ref.watch(loopsProvider);
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    final text = Theme.of(context).textTheme;
    void add() => context.go('/plan/loops/new');
    return Scaffold(
      appBar: AppBar(
        title: const Text('Loops'),
        actions: [
          if (loops.value?.isNotEmpty ?? false)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                onPressed: add,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  textStyle: text.labelLarge,
                ),
                child: const Text('Add a loop'),
              ),
            ),
        ],
      ),
      body: AsyncBody(
        value: loops,
        onRetry: () => ref.invalidate(fetchedLoopsProvider),
        builder: (loops) => RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(fetchedLoopsProvider);
            // Without signal the list just stays as it is.
            await ref
                .read(fetchedLoopsProvider.future)
                .then((_) {}, onError: (_) {});
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              if (loops.isEmpty) ...[
                Text(
                  'Add your first loop from a GPX file. MapMyRun and Garmin '
                  'Connect can both export one.',
                  style: text.bodyLarge,
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton(
                    onPressed: add,
                    child: const Text('Add a loop'),
                  ),
                ),
              ],
              for (final loop in loops) _LoopCard(loop, unit: unit),
            ],
          ),
        ),
      ),
    );
  }
}

class _LoopCard extends StatelessWidget {
  const _LoopCard(this.loop, {required this.unit});

  final Loop loop;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go('/plan/loops/${loop.id}'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 128,
                  height: 88,
                  child: LoopMap(
                    points: loop.points,
                    interactive: false,
                    credits: false, // too small for them: they're beside it
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      loop.name,
                      style: text.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      formatDistance(loop.distanceM, unit),
                      style: text.bodyMedium,
                    ),
                    Transform.translate(
                      offset: const Offset(-3, 0), // in line with the text
                      child: const MapCredits(),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
