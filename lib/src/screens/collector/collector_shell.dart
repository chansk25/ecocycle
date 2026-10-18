import 'package:flutter/material.dart';

import '../../models/app_models.dart';
import '../../services/home_collection_store.dart';
import '../../widgets/app_widgets.dart';
import 'home_collection_collector_page.dart';

class CollectorShell extends StatefulWidget {
  const CollectorShell({super.key, this.collectionStore});

  final HomeCollectionStore? collectionStore;

  @override
  State<CollectorShell> createState() => _CollectorShellState();
}

class _CollectorShellState extends State<CollectorShell> {
  int index = 0;

  static const navItems = [
    EcoNavItem(
      icon: Icons.assignment_outlined,
      activeIcon: Icons.assignment,
      label: 'Tasks',
    ),
    EcoNavItem(
      icon: Icons.route_outlined,
      activeIcon: Icons.route,
      label: 'Route',
    ),
    EcoNavItem(
      icon: Icons.verified_user_outlined,
      activeIcon: Icons.verified_user,
      label: 'Verify',
    ),
    EcoNavItem(
      icon: Icons.history_outlined,
      activeIcon: Icons.history,
      label: 'History',
    ),
    EcoNavItem(
      icon: Icons.person_outline,
      activeIcon: Icons.person,
      label: 'Me',
    ),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: HomeCollectionCollectorPage(
        view: index,
        store: widget.collectionStore,
      ),
    ),
    bottomNavigationBar: EcoBottomNav(
      selectedIndex: index,
      onSelected: (value) => setState(() => index = value),
      items: navItems,
    ),
  );
}
