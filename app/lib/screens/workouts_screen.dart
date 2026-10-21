import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../auth/auth.dart';
import '../providers.dart';
import '../sessions/session.dart';
import '../sessions/session_repository.dart';
import 'common.dart';

class WorkoutsScreen extends ConsumerWidget {
  const WorkoutsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workouts = ref.watch(workoutsProvider);
    final unfinished = ref.watch(unfinishedSessionsProvider).value ?? [];
    final email = ref.watch(signedInEmailProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Workouts'),
        actions: [if (email != null) _AccountMenu(email)],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.go('/workouts/new'),
        icon: const Icon(Icons.add),
        label: const Text('New workout'),
      ),
      body: AsyncBody(
        value: workouts,
        onRetry: () => ref.invalidate(workoutsProvider),
        builder: (list) => list.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'No workouts yet. Tap New workout to build one.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : RefreshIndicator(
                onRefresh: () => ref.refresh(workoutsProvider.future),
                child: ListView(
                  children: [
                    for (final session in unfinished) _ResumeCard(session),
                    for (final w in list)
                      ListTile(
                        title: Text(w.name),
                        subtitle: w.notes == null ? null : Text(w.notes!),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.go('/workouts/${w.id}'),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// A workout that's running or paused on this phone.
class _ResumeCard extends StatelessWidget {
  const _ResumeCard(this.session);

  final Session session;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    color: Theme.of(context).colorScheme.primaryContainer,
    child: ListTile(
      leading: const Icon(Icons.play_circle_fill, size: 36),
      title: Text('Resume ${session.name}'),
      subtitle: Text(session.isRunning ? 'In progress' : 'Paused'),
      onTap: () => context.go('/session/${session.id}'),
    ),
  );
}

/// Who's signed in, and signing out.
class _AccountMenu extends StatelessWidget {
  const _AccountMenu(this.email);

  final String email;

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: 'Account',
    icon: const Icon(Icons.account_circle_outlined),
    onSelected: (_) => signOut(),
    itemBuilder: (context) => [
      PopupMenuItem(enabled: false, child: Text('Signed in as $email')),
      const PopupMenuItem(value: 'sign-out', child: Text('Sign out')),
    ],
  );
}
