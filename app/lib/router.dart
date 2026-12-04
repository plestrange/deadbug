import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'activities/activity_screen.dart';
import 'activities/add_activity_screen.dart';
import 'auth/auth.dart';
import 'auth/sign_in_screen.dart';
import 'bands/bands.dart';
import 'bands/bands_screen.dart';
import 'editor/workout_editor_screen.dart';
import 'errors/error_log_screen.dart';
import 'history/edit_past_session_screen.dart';
import 'history/history_screen.dart';
import 'history/past_session_screen.dart';
import 'plan/plan_screen.dart';
import 'plan/reminders.dart';
import 'plan/run_plan_screen.dart';
import 'plan/template_screen.dart';
import 'progress/exercise_progress_screen.dart';
import 'progress/progress_screen.dart';
import 'screens/common.dart';
import 'screens/exercise_edit_screen.dart';
import 'screens/exercise_screen.dart';
import 'sessions/session_screen.dart';
import 'screens/exercises_screen.dart';
import 'screens/workout_screen.dart';
import 'screens/timer_settings_screen.dart';
import 'screens/workouts_screen.dart';

final router = GoRouter(
  initialLocation: '/plan',
  refreshListenable: authChanges,
  redirect: (context, state) {
    final atSignIn = state.matchedLocation == '/sign-in';
    if (!signedIn) return atSignIn ? null : '/sign-in';
    return atSignIn ? '/plan' : null;
  },
  routes: [
    GoRoute(
      path: '/sign-in',
      builder: (context, state) => const SignInScreen(),
    ),
    // Reached from the Workouts menu and the exercise editor.
    GoRoute(path: '/bands', builder: (context, state) => const BandsScreen()),
    GoRoute(
      path: '/errors',
      builder: (context, state) => const ErrorLogScreen(),
    ),
    GoRoute(
      path: '/session/:id',
      builder: (context, state) =>
          SessionScreen(id: state.pathParameters['id']!),
    ),
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => _TabsScaffold(shell: shell),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/plan',
              builder: (context, state) => const PlanScreen(),
              routes: [
                GoRoute(
                  path: 'template',
                  builder: (context, state) => const TemplateScreen(),
                ),
                GoRoute(
                  path: 'running',
                  builder: (context, state) => const RunPlansScreen(),
                  routes: [
                    GoRoute(
                      path: ':id',
                      builder: (context, state) => RunPlanEditorScreen(
                        id: state.pathParameters['id']!,
                        copyOf: state.uri.queryParameters['copy'],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/workouts',
              builder: (context, state) => const WorkoutsScreen(),
              routes: [
                GoRoute(
                  path: 'new',
                  builder: (context, state) => const WorkoutEditorScreen(),
                ),
                GoRoute(
                  path: 'timers',
                  builder: (context, state) => const TimerSettingsScreen(),
                ),
                // Before ':id', which would otherwise take "blocks".
                GoRoute(
                  path: 'blocks/new',
                  builder: (context, state) => const BlockEditorScreen(),
                ),
                GoRoute(
                  path: 'blocks/:blockId/edit',
                  builder: (context, state) =>
                      BlockEditorScreen(id: state.pathParameters['blockId']!),
                ),
                GoRoute(
                  path: ':id',
                  builder: (context, state) =>
                      WorkoutScreen(id: state.pathParameters['id']!),
                  routes: [
                    GoRoute(
                      path: 'edit',
                      builder: (context, state) =>
                          WorkoutEditorScreen(id: state.pathParameters['id']!),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/exercises',
              builder: (context, state) => const ExercisesScreen(),
              routes: [
                GoRoute(
                  path: ':id',
                  builder: (context, state) =>
                      ExerciseScreen(id: state.pathParameters['id']!),
                  routes: [
                    GoRoute(
                      path: 'edit',
                      builder: (context, state) =>
                          ExerciseEditScreen(id: state.pathParameters['id']!),
                    ),
                    GoRoute(
                      path: 'progress',
                      builder: (context, state) => ExerciseProgressScreen(
                        exerciseId: state.pathParameters['id']!,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/history',
              builder: (context, state) => const HistoryScreen(),
              routes: [
                // Before ':id', which would otherwise take "activities", and
                // ':activityId', which would take "new".
                GoRoute(
                  path: 'activities/new',
                  builder: (context, state) => const AddActivityScreen(),
                ),
                GoRoute(
                  path: 'activities/:activityId',
                  builder: (context, state) =>
                      ActivityScreen(id: state.pathParameters['activityId']!),
                  routes: [
                    GoRoute(
                      path: 'edit',
                      builder: (context, state) => AddActivityScreen(
                        id: state.pathParameters['activityId']!,
                      ),
                    ),
                  ],
                ),
                GoRoute(
                  path: ':id',
                  builder: (context, state) =>
                      PastSessionScreen(id: state.pathParameters['id']!),
                  routes: [
                    GoRoute(
                      path: 'edit',
                      builder: (context, state) => EditPastSessionScreen(
                        id: state.pathParameters['id']!,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/progress',
              builder: (context, state) => const ProgressScreen(),
              routes: [
                GoRoute(
                  path: ':id',
                  builder: (context, state) => ExerciseProgressScreen(
                    exerciseId: state.pathParameters['id']!,
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    ),
  ],
);

/// Bottom tabs: Plan, Workouts, Exercises, History and Progress.
class _TabsScaffold extends ConsumerWidget {
  const _TabsScaffold({required this.shell});

  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keep the morning reminder's days up to date while the app is open.
    ref.watch(reminderSyncProvider);
    // Load your bands early, so a workout has them without signal.
    ref.listen(bandsProvider, (_, _) {});
    return _tabs();
  }

  Widget _tabs() => KeyboardOnlyWhileTyping(
    child: Scaffold(
      body: shell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: shell.currentIndex,
        onDestinationSelected: (i) =>
            shell.goBranch(i, initialLocation: i == shell.currentIndex),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.today_outlined),
            selectedIcon: Icon(Icons.today),
            label: 'Plan',
          ),
          NavigationDestination(
            icon: Icon(Icons.list_alt_outlined),
            selectedIcon: Icon(Icons.list_alt),
            label: 'Workouts',
          ),
          NavigationDestination(
            icon: Icon(Icons.fitness_center_outlined),
            selectedIcon: Icon(Icons.fitness_center),
            label: 'Exercises',
          ),
          NavigationDestination(icon: Icon(Icons.history), label: 'History'),
          NavigationDestination(
            icon: Icon(Icons.show_chart),
            label: 'Progress',
          ),
        ],
      ),
    ),
  );
}
