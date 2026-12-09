import 'package:flutter/material.dart';

import 'common.dart';

/// The five tabs: along the bottom on a phone, down the left side on a
/// computer, with [child] (the current tab) in the centred column.
class AppTabs extends StatelessWidget {
  const AppTabs({
    super.key,
    required this.current,
    required this.onTab,
    required this.child,
  });

  final int current;
  final ValueChanged<int> onTab;
  final Widget child;

  static const tabs = [
    (Icons.today_outlined, Icons.today, 'Plan'),
    (Icons.list_alt_outlined, Icons.list_alt, 'Workouts'),
    (Icons.fitness_center_outlined, Icons.fitness_center, 'Exercises'),
    (Icons.history, Icons.history, 'History'),
    (Icons.show_chart, Icons.show_chart, 'Progress'),
  ];

  @override
  Widget build(BuildContext context) {
    final page = PageColumn(child: child);
    if (MediaQuery.sizeOf(context).width < railWidth) {
      return Scaffold(
        body: page,
        bottomNavigationBar: NavigationBar(
          selectedIndex: current,
          onDestinationSelected: onTab,
          destinations: [
            for (final (icon, selected, label) in tabs)
              NavigationDestination(
                icon: Icon(icon),
                selectedIcon: Icon(selected),
                label: label,
              ),
          ],
        ),
      );
    }
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: current,
            onDestinationSelected: onTab,
            labelType: NavigationRailLabelType.all,
            destinations: [
              for (final (icon, selected, label) in tabs)
                NavigationRailDestination(
                  icon: Icon(icon),
                  selectedIcon: Icon(selected),
                  label: Text(label),
                ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: page),
        ],
      ),
    );
  }
}
