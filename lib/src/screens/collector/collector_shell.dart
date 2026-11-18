import 'package:flutter/material.dart';
import '../../widgets/staff_interactions.dart';

import '../../models/app_models.dart';
import '../../services/home_collection_store.dart';
import '../../services/bin_clearance_store.dart';
import '../../services/notification_store.dart';
import '../../services/collector_schedule_store.dart';
import '../../theme/app_icons.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/motion.dart';
import 'home_collection_collector_page.dart';

class CollectorShell extends StatefulWidget {
  const CollectorShell({
    super.key,
    this.collectionStore,
    this.clearanceStore,
    this.notificationStore,
    this.scheduleStore,
  });

  final HomeCollectionStore? collectionStore;
  final ClearanceStore? clearanceStore;
  final NotificationStore? notificationStore;
  final CollectorScheduleStore? scheduleStore;

  @override
  State<CollectorShell> createState() => _CollectorShellState();
}

class _CollectorShellState extends State<CollectorShell> {
  int index = 0;

  static const navItems = [
    EcoNavItem(
      icon: AppIcons.clipboard,
      activeIcon: AppIcons.clipboardSolid,
      label: 'Tasks',
    ),
    EcoNavItem(
      icon: AppIcons.route,
      activeIcon: AppIcons.routeSolid,
      label: 'Route',
    ),
    EcoNavItem(
      icon: AppIcons.shieldCheck,
      activeIcon: AppIcons.shieldCheckSolid,
      label: 'Verify',
    ),
    EcoNavItem(
      icon: AppIcons.history,
      activeIcon: AppIcons.history,
      label: 'History',
    ),
    EcoNavItem(
      icon: AppIcons.user,
      activeIcon: AppIcons.userSolid,
      label: 'Me',
    ),
  ];

  @override
  Widget build(BuildContext context) => StaffAppearance(
    child: Scaffold(
      body: SafeArea(
        bottom: false,
        child: TabSwitchTransition(
          index: index,
          child: HomeCollectionCollectorPage(
            view: index,
            store: widget.collectionStore,
            clearanceStore: widget.clearanceStore,
            notificationStore: widget.notificationStore,
            scheduleStore: widget.scheduleStore,
            onOpenTasks: () => setState(() => index = 0),
          ),
        ),
      ),
      bottomNavigationBar: EcoBottomNav(
        selectedIndex: index,
        onSelected: (value) => setState(() => index = value),
        items: navItems,
      ),
    ),
  );
}
