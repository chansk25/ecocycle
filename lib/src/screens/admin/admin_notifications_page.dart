import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/notification_data.dart';
import '../../models/service_flow_data.dart';
import '../../services/notification_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/app_confirmation.dart';
import '../../widgets/notification_email_admin_panel.dart';
import 'admin_widgets.dart';

/// Notification composer (Project 1 Figure 4.45), sent notices and the
/// switches for automatic notifications.
class AdminNotificationsPage extends StatefulWidget {
  const AdminNotificationsPage({super.key, this.store});

  final NotificationStore? store;

  @override
  State<AdminNotificationsPage> createState() => _AdminNotificationsPageState();
}

class _AdminNotificationsPageState extends State<AdminNotificationsPage> {
  late final NotificationStore _store =
      widget.store ?? SupabaseNotificationStore(Supabase.instance.client);
  final _title = TextEditingController();
  final _body = TextEditingController();
  String _subsystem = 'home_collection';
  String _audience = 'customers';
  String _settingsCategory = 'all';
  Future<int>? _recipients;
  Future<List<Announcement>>? _sent;
  Future<List<NotificationSetting>>? _settings;
  final _settingOverrides = <String, bool>{};
  bool _sending = false, _confirming = false;
  String? get _owner => switch (_store) {
    NotificationAccountSource source => source.notificationUserId,
    _ => null,
  };
  String? _formError;

  @override
  void initState() {
    super.initState();
    _title.addListener(_redraw);
    _body.addListener(_redraw);
    _reload();
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _redraw() => setState(() {});

  void _reload() => setState(() {
    _recipients = _store.audienceCount(_audience);
    _sent = _store.loadAnnouncements();
    _settings = _store.loadSettings();
    _settingOverrides.clear();
  });

  void _message(String text, {String? title, bool error = false}) =>
      AppNotice.show(
        context,
        text,
        title: title,
        kind: error ? NoticeKind.error : NoticeKind.success,
      );

  Future<void> _send() async {
    if (_sending || _confirming) return;
    final title = _title.text.trim();
    final body = _body.text.trim();
    if (title.length < 3 || title.length > 80) {
      setState(() => _formError = 'Enter a title of 3 to 80 characters.');
      return;
    }
    if (body.length < 5 || body.length > 500) {
      setState(() => _formError = 'Enter a message of 5 to 500 characters.');
      return;
    }
    final requestOwner = _owner;
    final subsystem = _subsystem, audience = _audience;
    setState(() {
      _formError = null;
      _confirming = true;
    });
    final count = await _recipients?.catchError((Object _) => -1);
    if (!mounted) return;
    final confirmed = await showEcoConfirmation(
      context: context,
      title: 'Send notice?',
      target: title,
      subtitle:
          '${announcementSubsystems[subsystem]} · ${announcementAudiences[audience]}',
      message: count == null || count < 0
          ? 'Send this message to the selected audience in their notification centre?'
          : 'Send this message to $count ${count == 1 ? 'person' : 'people'} in their notification centre?',
      confirmLabel: 'Confirm send',
      canConfirm: () => mounted && requestOwner == _owner && !_sending,
    );
    if (!mounted) return;
    setState(() => _confirming = false);
    if (confirmed != true || requestOwner != _owner) return;
    setState(() => _sending = true);
    try {
      final sent = await _store.sendAnnouncement(
        subsystem: subsystem,
        audience: audience,
        title: title,
        body: body,
      );
      if (!mounted || requestOwner != _owner) return;
      _title.clear();
      _body.clear();
      _message(
        'Notice sent to $sent ${sent == 1 ? 'person' : 'people'}.',
        title: 'Notice sent successfully!',
      );
      _reload();
    } catch (error) {
      if (mounted) {
        _message(
          notificationErrorMessage(error),
          title: 'Notification action unsuccessful',
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _delete(Announcement notice) async {
    if (_sending || _confirming) return;
    final requestOwner = _owner;
    setState(() => _confirming = true);
    final confirmed = await showEcoConfirmation(
      context: context,
      title: 'Delete notice?',
      target: notice.title,
      message:
          'Remove this notice from all ${notice.recipientCount} recipients’ notification centres?',
      confirmLabel: 'Confirm delete',
      canConfirm: () => mounted && requestOwner == _owner && !_sending,
      destructive: true,
    );
    if (!mounted) return;
    setState(() => _confirming = false);
    if (confirmed != true || requestOwner != _owner) return;
    try {
      await _store.deleteAnnouncement(notice.id);
      if (!mounted || requestOwner != _owner) return;
      _message('Notice deleted.', title: 'Notice deleted successfully!');
      setState(() {
        _sent = _store.loadAnnouncements();
      });
    } catch (error) {
      if (mounted) {
        _message(
          notificationErrorMessage(error),
          title: 'Notification action unsuccessful',
          error: true,
        );
      }
    }
  }

  Future<void> _toggle(NotificationSetting setting, bool enabled) async {
    setState(() => _settingOverrides[setting.eventKey] = enabled);
    try {
      await _store.setSetting(setting.eventKey, enabled);
    } catch (error) {
      if (!mounted) return;
      setState(() => _settingOverrides.remove(setting.eventKey));
      _message(
        notificationErrorMessage(error),
        title: 'Notification action unsuccessful',
        error: true,
      );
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
              title: 'Notification Composer',
              subtitle:
                  'Shared notices with explicit subsystem targeting, plus automatic alerts',
              owner: 'Messaging',
            ),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _reload,
            icon: Icon(AppIcons.refresh, color: context.colors.green),
          ),
        ],
      ),
      const SizedBox(height: 22),
      LayoutBuilder(
        builder: (context, constraints) {
          final compose = _composeCard();
          final preview = _previewCard();
          if (constraints.maxWidth < 860) {
            return Column(
              children: [compose, const SizedBox(height: 16), preview],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: compose),
              const SizedBox(width: 16),
              Expanded(flex: 5, child: preview),
            ],
          );
        },
      ),
      const SizedBox(height: 18),
      _sentCard(),
      const SizedBox(height: 18),
      _settingsCard(),
      if (widget.store == null) ...[
        const SizedBox(height: 18),
        const NotificationEmailAdminPanel(),
      ],
    ],
  );

  Widget _composeCard() => SurfaceCard(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Compose message',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 14),
        ecoSelectField<String>(
          context,
          key: const Key('notice-subsystem'),
          initialValue: _subsystem,
          decoration: const InputDecoration(labelText: 'Subsystem'),
          items: [
            for (final entry in announcementSubsystems.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: (value) =>
              setState(() => _subsystem = value ?? _subsystem),
        ),
        const SizedBox(height: 16),
        ecoSelectField<String>(
          context,
          key: const Key('notice-audience'),
          initialValue: _audience,
          decoration: const InputDecoration(labelText: 'Audience'),
          items: [
            for (final entry in announcementAudiences.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: (value) {
            if (value == null || value == _audience) return;
            setState(() {
              _audience = value;
              _recipients = _store.audienceCount(value);
            });
          },
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('notice-title'),
          controller: _title,
          readOnly: _sending || _confirming,
          maxLength: 80,
          decoration: const InputDecoration(labelText: 'Title'),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('notice-body'),
          controller: _body,
          readOnly: _sending || _confirming,
          minLines: 3,
          maxLines: 5,
          maxLength: 500,
          decoration: const InputDecoration(
            labelText: 'Message',
            alignLabelWithHint: true,
          ),
        ),
        if (_formError != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              _formError!,
              style: TextStyle(color: context.colors.red),
            ),
          ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            key: const Key('send-notice'),
            onPressed: _sending || _confirming ? null : _send,
            icon: const Icon(AppIcons.bell),
            label: Text(_sending ? 'Sending...' : 'Send notice'),
          ),
        ),
      ],
    ),
  );

  Widget _previewCard() {
    final title = _title.text.trim();
    final body = _body.text.trim();
    return SurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Delivery preview',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: context.colors.field,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(color: context.colors.lineSoft),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title.isEmpty ? 'Notice title' : title,
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: title.isEmpty
                              ? context.colors.muted
                              : context.colors.ink,
                        ),
                      ),
                    ),
                    const Text(
                      'Now',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  body.isEmpty ? 'Your message appears here.' : body,
                  style: TextStyle(color: context.colors.muted, height: 1.35),
                ),
                const SizedBox(height: 8),
                Text(
                  announcementSubsystems[_subsystem]!,
                  style: TextStyle(
                    color: context.colors.muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FutureBuilder<int>(
                  future: _recipients,
                  builder: (context, snapshot) => _PreviewStat(
                    value: snapshot.hasError
                        ? '—'
                        : snapshot.hasData
                        ? '${snapshot.data}'
                        : '...',
                    label: 'Recipients',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: _PreviewStat(value: 'In-app', label: 'Channel'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Recipients see the notice in their notification center. '
            'Deleting a notice removes it for everyone.',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _sentCard() => SurfaceCard(
    padding: EdgeInsets.zero,
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 16, 18, 12),
            child: Text(
              'Sent notices',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
            ),
          ),
          Divider(height: 1, color: context.colors.line),
          FutureBuilder<List<Announcement>>(
            future: _sent,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return _PanelMessage(notificationErrorMessage(snapshot.error!));
              }
              if (!snapshot.hasData) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final notices = snapshot.data!;
              if (notices.isEmpty) {
                return const _PanelMessage('No notices sent yet.');
              }
              return Column(
                children: [
                  for (final notice in notices)
                    ListTile(
                      leading: const SoftIcon(
                        icon: AppIcons.broadcast,
                        color: AppColors.purple,
                        size: 40,
                      ),
                      title: Text(
                        notice.title,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(
                        '${announcementSubsystems[notice.subsystem] ?? notice.subsystem} · '
                        '${announcementAudiences[notice.audience] ?? notice.audience} · '
                        '${notice.recipientCount} recipients · '
                        '${formatDayTime(notice.createdAt)}\n${notice.body}',
                      ),
                      isThreeLine: true,
                      trailing: IconButton(
                        tooltip: 'Delete notice',
                        onPressed: () => _delete(notice),
                        icon: Icon(AppIcons.trash, color: context.colors.red),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );

  Widget _settingsCard() => SurfaceCard(
    padding: EdgeInsets.zero,
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 16, 18, 4),
            child: Text(
              'Automatic notifications',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(18, 0, 18, 12),
            child: Text(
              'Choose which Smart Bin, reward, collection and marketplace events create alerts.',
              style: TextStyle(color: context.colors.muted, fontSize: 12),
            ),
          ),
          Divider(height: 1, color: context.colors.line),
          FutureBuilder<List<NotificationSetting>>(
            future: _settings,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return _PanelMessage(notificationErrorMessage(snapshot.error!));
              }
              if (!snapshot.hasData) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final groups = <String, List<NotificationSetting>>{};
              for (final setting in snapshot.data!) {
                if (_settingsCategory != 'all' &&
                    setting.category != _settingsCategory) {
                  continue;
                }
                groups.putIfAbsent(setting.audience, () => []).add(setting);
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final category in const [
                          ('all', 'All'),
                          ('smart_bin', 'Smart Bin'),
                          ('reward', 'Rewards'),
                          ('collection', 'Collection'),
                          ('market', 'Marketplace'),
                        ])
                          ChoiceChip(
                            label: FilterCountLabel(
                              category.$2,
                              snapshot.data!
                                  .where(
                                    (s) =>
                                        const {
                                          'customer',
                                          'collector',
                                          'admin',
                                        }.contains(s.audience) &&
                                        (category.$1 == 'all' ||
                                            s.category == category.$1),
                                  )
                                  .length,
                              selected: _settingsCategory == category.$1,
                            ),
                            selected: _settingsCategory == category.$1,
                            onSelected: (_) =>
                                setState(() => _settingsCategory = category.$1),
                          ),
                      ],
                    ),
                  ),
                  for (final audience in const [
                    ('customer', 'Customers'),
                    ('collector', 'Collectors'),
                    ('admin', 'Admins'),
                  ])
                    if (groups[audience.$1] case final settings?) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 14, 18, 2),
                        child: Text(
                          audience.$2.toUpperCase(),
                          style: TextStyle(
                            color: context.colors.muted,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      for (final setting in settings)
                        SwitchListTile.adaptive(
                          dense: true,
                          title: Text(setting.label),
                          value:
                              _settingOverrides[setting.eventKey] ??
                              setting.enabled,
                          onChanged: (value) => _toggle(setting, value),
                        ),
                    ],
                  const SizedBox(height: 8),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );
}

class _PreviewStat extends StatelessWidget {
  const _PreviewStat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: context.colors.panel,
      borderRadius: BorderRadius.circular(AppRadii.md),
      border: Border.all(color: context.colors.lineSoft),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
      ],
    ),
  );
}

class _PanelMessage extends StatelessWidget {
  const _PanelMessage(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(22),
    child: Text(text, style: TextStyle(color: context.colors.muted)),
  );
}
