import 'package:ecocycle/src/widgets/app_notice.dart';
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
  bool _isOwner = false;
  bool _loading = false;
  final _busyIds = <String>{};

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

  void _reload() {
    if (_loading) return;
    setState(() {
      _loading = true;
      _isOwner = false;
      _users = _loadUsers();
    });
  }

  Future<List<AdminUser>> _loadUsers() async {
    try {
      final result = await Future.wait<Object>([
        _store.loadUsers(),
        _store.isOwnerAdmin(),
      ]);
      if (mounted) setState(() => _isOwner = result[1] == true);
      return result[0] as List<AdminUser>;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _canManage(AdminUser user) =>
      !_loading &&
      !_busyIds.contains(user.id) &&
      user.canBeManagedBy(actorId: _store.currentUserId, owner: _isOwner);

  void _message(String text) => AppNotice.show(context, text);

  /// Whether [user] is listed under [filter] with the current search text.
  bool _visible(AdminUser user, [String? filter]) {
    filter ??= _filter;
    final matchesFilter = switch (filter) {
      'all' => true,
      'inactive' => !user.isActive,
      _ => user.role == filter && user.isActive,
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
    if (!_canManage(user)) return;
    final role = await showEcoDialog<String>(
      context: context,
      builder: (_) => _RoleDialog(user: user, isOwner: _isOwner),
    );
    if (role == null || role == user.role || !mounted) return;
    if (!_canManage(user) || (role == 'admin' && !_isOwner)) return;
    setState(() => _busyIds.add(user.id));
    try {
      await _store.setUserRole(user.id, role);
      if (!mounted) return;
      _message(
        '${user.displayName} is now ${accountRoles[role]!.toLowerCase()}.',
      );
      _reload();
    } catch (error) {
      if (mounted) _message(adminErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busyIds.remove(user.id));
    }
  }

  Future<void> _setActive(AdminUser user, bool active) async {
    if (!_canManage(user)) return;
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
    if (!_canManage(user)) return;
    setState(() => _busyIds.add(user.id));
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
    } finally {
      if (mounted) setState(() => _busyIds.remove(user.id));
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
              owner: 'Permissions',
            ),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _reload,
            icon: Icon(AppIcons.refresh, color: context.colors.green),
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
                child: FutureBuilder<List<AdminUser>>(
                  future: _users,
                  builder: (context, snapshot) => Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final entry in _filters.entries)
                        ChoiceChip(
                          label: FilterCountLabel(
                            entry.value,
                            snapshot.data
                                ?.where((u) => _visible(u, entry.key))
                                .length,
                            selected: _filter == entry.key,
                          ),
                          selected: _filter == entry.key,
                          onSelected: (_) =>
                              setState(() => _filter = entry.key),
                        ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: context.colors.line),
              FutureBuilder<List<AdminUser>>(
                future: _users,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return AdminPanelMessage(
                      adminErrorMessage(snapshot.error!),
                    );
                  }
                  if (!snapshot.hasData) return const AdminLoading();
                  final users = snapshot.data!
                      .where((u) => _visible(u))
                      .toList();
                  if (users.isEmpty) {
                    return const AdminPanelMessage('No accounts match.');
                  }
                  return Column(
                    children: [
                      for (final (i, user) in users.indexed) ...[
                        if (i > 0)
                          Divider(height: 1, color: context.colors.lineSoft),
                        _UserTile(
                          user: user,
                          isSelf: user.id == _store.currentUserId,
                          canEdit: _canManage(user),
                          busy: _busyIds.contains(user.id),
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
    required this.canEdit,
    required this.busy,
    required this.onChangeRole,
    required this.onSetActive,
  });

  final AdminUser user;
  final bool isSelf;
  final bool canEdit;
  final bool busy;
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
                color: context.colors.tone(_roleColor(user.role)),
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
                  style: TextStyle(color: context.colors.muted),
                ),
                Text(
                  'Joined ${formatDay(user.createdAt)} · $seen',
                  style: TextStyle(color: context.colors.muted, fontSize: 12),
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
                : user.isOwner
                ? 'The owner account is protected'
                : user.isDeleted
                ? 'Deleted by its owner'
                : 'Only the owner can manage admin accounts',
            icon: busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(AppIcons.tune),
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
  const _RoleDialog({required this.user, required this.isOwner});

  final AdminUser user;
  final bool isOwner;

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
    'admin':
        'Runs operations in the admin console. Only the owner manages admin accounts.',
  };

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    cancelAction: TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    title: Text('Role for ${widget.user.displayName}'),
    content: RadioGroup<String>(
      groupValue: _role,
      onChanged: (value) => setState(() => _role = value ?? _role),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final entry in accountRoles.entries.where(
            (entry) => widget.isOwner || entry.key != 'admin',
          ))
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
