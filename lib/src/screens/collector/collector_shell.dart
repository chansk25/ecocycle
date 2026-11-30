import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../services/collector_nav_updates.dart';
import 'package:flutter/material.dart';
import '../../widgets/staff_interactions.dart';

import '../../models/app_models.dart';
import '../../services/home_collection_store.dart';
import '../../services/bin_clearance_store.dart';
import '../../services/notification_store.dart';
import '../../services/collector_schedule_store.dart';
import '../../theme/app_icons.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';
import '../auth/login_screen.dart';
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

  final updates = CollectorNavUpdates();
  StreamSubscription<String?>? _accounts;
  bool _routeOpen = false;

  @override
  void initState() {
    super.initState();
    _bindAccount();
  }

  void _bindAccount() {
    _accounts?.cancel();
    _accounts = null;
    NotificationStore? store = widget.notificationStore;
    if (store == null) {
      try {
        store = SupabaseNotificationStore(
          Supabase.instance.client,
          role: LoginRole.collector,
        );
      } catch (_) {
        // Standalone previews can provide a collection store without an auth session.
      }
    }
    if (store case NotificationAccountSource source) {
      updates.bind(source.notificationUserId);
      _accounts = source.notificationAccountChanges.listen((id) {
        if (!mounted || id == updates.owner) return;
        updates.bind(id);
        _select(0);
      });
    }
  }

  @override
  void didUpdateWidget(CollectorShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notificationStore != widget.notificationStore) _bindAccount();
  }

  @override
  void dispose() {
    _accounts?.cancel();
    updates.dispose();
    super.dispose();
  }

  void _select(int next) {
    updates.visit(next);
    setState(() {
      index = next;
      _routeOpen = false;
    });
  }

  static const navItems = [
    EcoNavItem(
      icon: AppIcons.clipboard,
      activeIcon: AppIcons.clipboardSolid,
      label: 'Tasks',
    ),
    EcoNavItem(
      icon: Icons.calendar_month_outlined,
      activeIcon: Icons.calendar_month,
      label: 'Schedule',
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
  Widget build(BuildContext context) {
    // Auth can clear the local account before the sign-out request finishes.
    if (_accounts != null && updates.owner == null) return const LoginScreen();
    return _workspace();
  }

  Widget _workspace() => PopScope(
    canPop: !_routeOpen,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && _routeOpen) _select(0);
    },
    child: StaffAppearance(
      field: true,
      // One backdrop behind every tab and the floating bar.
      child: EcoBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          // Lists run beneath the floating bar and pad themselves clear of it.
          extendBody: true,
          body: SafeArea(
            bottom: false,
            child: TabSwitchTransition(
              index: index,
              child: HomeCollectionCollectorPage(
                key: ValueKey(updates.owner),
                view: _routeOpen ? 1 : const [0, 2, 3, 4][index],
                navUpdates: updates,
                onOpenRoute: () => setState(() => _routeOpen = true),
                store: widget.collectionStore,
                clearanceStore: widget.clearanceStore,
                notificationStore: widget.notificationStore,
                scheduleStore: widget.scheduleStore,
                onOpenTasks: () => _select(0),
              ),
            ),
          ),
          bottomNavigationBar: ValueListenableBuilder<Set<int>>(
            valueListenable: updates,
            builder: (_, dots, _) => EcoBottomNav(
              updatedTabs: dots,
              selectedIndex: index,
              onSelected: _select,
              items: navItems,
            ),
          ),
        ),
      ),
    ),
  );
}
