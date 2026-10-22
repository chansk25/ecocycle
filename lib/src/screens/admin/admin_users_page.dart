import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/admin_data.dart';
import '../../models/app_models.dart';
import '../../models/service_flow_data.dart';
import '../../services/admin_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import 'admin_widgets.dart';

/// Account directory with role and access changes (Project 1 section 4.3,
/// User Management). The server refuses changes that would strand open work
/// or leave EcoCycle without an active admin.
class AdminUsersPage extends StatefulWidget {
  const AdminUsersPage({super.key, this.store});

  final AdminStore? store;

  @override
  State<AdminUsersPage> createState() => _AdminUsersPageState();
}

class _AdminUsersPageState extends State<AdminUsersPage> {
  late final AdminStore _store =
      widget.store ?? SupabaseAdminStore(Supabase.instance.client);
  final _search = TextEditingController();
  Future<List<AdminUser>>? _users;
  String _filter = 'all';

  static const _filters = <String, String>{
    'all': 'All',
    'customer': 'Customers',
    'collector': 'Collectors',
    'admin': 'Admins',
    'inactive': 'Inactive',
  };

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    _reload();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reload() => setState(() {
    _users = _store.loadUsers();
  });

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  bool _visible(AdminUser user) {
    final matchesFilter = switch (_filter) {
      'all' => true,
      'inactive' => !user.isActive,
      _ => user.role == _filter && user.isActive,
    };
    if (!matchesFilter) return false;
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return true;
    return [
      user.displayName,
      user.email ?? '',
      user.phone ?? '',
    ].any((value) => value.toLowerCase().contains(query));
  }

  Future<void> _changeRole(AdminUser user) async {
    final role = await showDialog<String>(
      context: context,
      builder: (_) => _RoleDialog(user: user),
    );
    if (role == null || role == user.role || !mounted) return;
    try {
      await _store.setUserRole(user.id, role);
      if (!mounted) return;
      _message(
        '${user.displayName} is now ${accountRoles[role]!.toLowerCase()}.',
      );
      _reload();
    } catch (error) {
      if (mounted) _message(adminErrorMessage(error));
    }
  }

  Future<void> _setActive(AdminUser user, bool active) async {
    final confirmed = await confirmAdminAction(
      context,
      title: active ? 'Reactivate account?' : 'Deactivate account?',
      message: active
          ? '${user.displayName} can sign in again with their current role.'
          : '${user.displayName} is signed out of EcoCycle features and cannot '
                'make bookings, take pickups or open the admin console. '
                'Their history is kept.',
      confirmLabel: active ? 'Reactivate' : 'Deactivate',
      destructive: !active,
    );
    if (!confirmed || !mounted) return;
    try {
      await _store.setUserStatus(user.id, active);
      if (!mounted) return;
      _message(
        active
            ? '${user.displayName} was reactivated.'
            : '${user.displayName} was deactivated.',
      );
      _reload();
    } catch (error) {
      if (mounted) _message(adminErrorMessage(error));
    }
  }

  @override
  Widget build(BuildContext context) => AppPage(
    maxWidth: 1240,
    padding: const EdgeInsets.fromLTRB(26, 25, 26, 36),
    children: [
      Row(
        children: [
          const Expanded(
            child: AdminHeader(
              title: 'Users & Roles',
              subtitle: 'Account directory, roles and access',
              owner: 'Live',
            ),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _reload,
            icon: const Icon(AppIcons.refresh, color: AppColors.green),
          ),
        ],
      ),
      const SizedBox(height: 22),
      FutureBuilder<List<AdminUser>>(
        future: _users,
        builder: (context, snapshot) {
          final users = snapshot.data ?? const <AdminUser>[];
          int active(String role) =>
              users.where((u) => u.role == role && u.isActive).length;
          return StatsRow(
            stats: [
              StatData(
                snapshot.hasData ? '${active('customer')}' : '—',
                'Active customers',
                AppIcons.user,
              ),
              StatData(
                snapshot.hasData ? '${active('collector')}' : '—',
                'Active collectors',
                AppIcons.truck,
                color: AppColors.blue,
              ),
              StatData(
                snapshot.hasData ? '${active('admin')}' : '—',
                'Active admins',
                AppIcons.shieldCheck,
                color: AppColors.purple,
              ),
              StatData(
                snapshot.hasData
                    ? '${users.where((u) => !u.isActive).length}'
                    : '—',
                'Inactive or deleted',
                AppIcons.userX,
                color: AppColors.red,
              ),
            ],
          );
        },
      ),
      const SizedBox(height: 18),
      SurfaceCard(
        padding: EdgeInsets.zero,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const AdminCardTitle(
                'Accounts',
                subtitle:
                    'Change a role or deactivate an account. Staff with active '
                    'pickups must hand them over first.',
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                child: TextField(
                  key: const Key('user-search'),
                  controller: _search,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(AppIcons.search),
                    hintText: 'Search name, email or phone',
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in _filters.entries)
                      ChoiceChip(
                        label: Text(entry.value),
                        selected: _filter == entry.key,
                        onSelected: (_) => setState(() => _filter = entry.key),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppColors.line),
              FutureBuilder<List<AdminUser>>(
                future: _users,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return AdminPanelMessage(
                      adminErrorMessage(snapshot.error!),
                    );
                  }
                  if (!snapshot.hasData) return const AdminLoading();
                  final users = snapshot.data!.where(_visible).toList();
                  if (users.isEmpty) {
                    return const AdminPanelMessage('No accounts match.');
                  }
                  return Column(
                    children: [
                      for (final (i, user) in users.indexed) ...[
                        if (i > 0)
                          const Divider(height: 1, color: AppColors.lineSoft),
                        _UserTile(
                          user: user,
                          isSelf: user.id == _store.currentUserId,
                          onChangeRole: () => _changeRole(user),
                          onSetActive: (active) => _setActive(user, active),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

Color _roleColor(String role) => switch (role) {
  'admin' => AppColors.purple,
  'collector' => AppColors.blue,
  _ => AppColors.green,
};

class _UserTile extends StatelessWidget {
  const _UserTile({
    required this.user,
    required this.isSelf,
    required this.onChangeRole,
    required this.onSetActive,
  });

  final AdminUser user;
  final bool isSelf;
  final VoidCallback onChangeRole;
  final ValueChanged<bool> onSetActive;

  @override
  Widget build(BuildContext context) {
    final contact = [
      if (user.email case final email? when email.isNotEmpty) email,
      if (user.phone case final phone? when phone.isNotEmpty) phone,
    ].join(' · ');
    final seen = user.lastLoginAt == null
        ? 'Never signed in'
        : 'Last sign-in ${formatDayTime(user.lastLoginAt!)}';
    final statusColor = user.isActive ? AppColors.green : AppColors.red;
    final canEdit = !isSelf && !user.isDeleted;
    return Padding(
      key: ValueKey('user-${user.id}'),
      padding: const EdgeInsets.fromLTRB(18, 12, 8, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            backgroundColor: _roleColor(user.role).withValues(alpha: 0.14),
            child: Text(
              user.displayName.isEmpty
                  ? '?'
                  : user.displayName[0].toUpperCase(),
              style: TextStyle(
                color: _roleColor(user.role),
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isSelf ? '${user.displayName} (you)' : user.displayName,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                Text(
                  contact.isEmpty ? 'No contact details' : contact,
                  style: const TextStyle(color: AppColors.muted),
                ),
                Text(
                  'Joined ${formatDay(user.createdAt)} · $seen',
                  style: const TextStyle(color: AppColors.muted, fontSize: 12),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    StatusBadge(user.roleLabel, color: _roleColor(user.role)),
                    StatusBadge(user.statusLabel, color: statusColor),
                  ],
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            key: ValueKey('user-menu-${user.id}'),
            enabled: canEdit,
            tooltip: canEdit
                ? 'Manage account'
                : isSelf
                ? 'You cannot change your own account'
                : 'Deleted by its owner',
            icon: const Icon(AppIcons.tune),
            onSelected: (value) => switch (value) {
              'role' => onChangeRole(),
              'deactivate' => onSetActive(false),
              _ => onSetActive(true),
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'role', child: Text('Change role')),
              if (user.isActive)
                const PopupMenuItem(
                  value: 'deactivate',
                  child: Text('Deactivate account'),
                )
              else
                const PopupMenuItem(
                  value: 'reactivate',
                  child: Text('Reactivate account'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RoleDialog extends StatefulWidget {
  const _RoleDialog({required this.user});

  final AdminUser user;

  @override
  State<_RoleDialog> createState() => _RoleDialogState();
}

class _RoleDialogState extends State<_RoleDialog> {
  late String _role = widget.user.role;

  static const _notes = <String, String>{
    'customer': 'Books pickups, appraises devices and shops the marketplace.',
    'collector':
        'Takes assigned pickups. Add a vehicle number and area in Collectors '
        'before assigning work.',
    'admin': 'Full access to the admin console, including this page.',
  };

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Role for ${widget.user.displayName}'),
    content: RadioGroup<String>(
      groupValue: _role,
      onChanged: (value) => setState(() => _role = value ?? _role),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final entry in accountRoles.entries)
            RadioListTile<String>(
              key: ValueKey('role-${entry.key}'),
              value: entry.key,
              title: Text(entry.value),
              subtitle: Text(_notes[entry.key]!),
              contentPadding: EdgeInsets.zero,
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('save-role'),
        onPressed: _role == widget.user.role
            ? null
            : () => Navigator.pop(context, _role),
        child: const Text('Save role'),
      ),
    ],
  );
}
