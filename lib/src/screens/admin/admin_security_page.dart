import '../../widgets/history_preview.dart';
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

/// Access overview, the demo switch and recent sign-in activity.
class AdminSecurityPage extends StatefulWidget {
  const AdminSecurityPage({super.key, this.store});

  final AdminStore? store;

  @override
  State<AdminSecurityPage> createState() => _AdminSecurityPageState();
}

class _AdminSecurityPageState extends State<AdminSecurityPage> {
  late final AdminStore _store =
      widget.store ?? SupabaseAdminStore(Supabase.instance.client);
  Future<SecurityOverview>? _overview;
  bool? _demoOverride;
  bool _savingDemo = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() => setState(() {
    _overview = _store.securityOverview();
    _demoOverride = null;
  });

  void _message(String text) => AppNotice.show(context, text);

  Future<void> _setDemo(bool enabled) async {
    if (enabled) {
      final confirmed = await confirmAdminAction(
        context,
        title: 'Turn on demo shortcuts?',
        message:
            'Collectors can then mark arrival without being within 200 m, '
            'start a pickup before its date, report a visit problem away from '
            'the address and skip the handover code. Approved Smart Bin test '
            'accounts can also save test deposits in the normal records and earn redeemable wallet points. Use only for testing.',
        confirmLabel: 'Turn on',
        destructive: true,
      );
      if (!confirmed || !mounted) return;
    }
    setState(() {
      _demoOverride = enabled;
      _savingDemo = true;
    });
    try {
      await _store.setDemoMode(enabled);
      if (mounted) {
        _message(
          enabled ? 'Demo shortcuts are on.' : 'Demo shortcuts are off.',
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _demoOverride = null);
      _message(adminErrorMessage(error));
    } finally {
      if (mounted) setState(() => _savingDemo = false);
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
              title: 'Security',
              subtitle: 'Access overview, demo shortcuts and sign-in activity',
              owner: 'Controls',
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
      const AppearanceSettings(),
      const SizedBox(height: 22),
      FutureBuilder<SecurityOverview>(
        future: _overview,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return SurfaceCard(child: Text(adminErrorMessage(snapshot.error!)));
          }
          if (!snapshot.hasData) return const AdminLoading();
          final overview = snapshot.data!;
          final demo = _demoOverride ?? overview.demoMode;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StatsRow(
                stats: [
                  StatData(
                    '${overview.totalActive}',
                    'Active accounts',
                    AppIcons.userCheck,
                  ),
                  StatData(
                    '${overview.activeUsers['admin'] ?? 0}',
                    'Active admins',
                    AppIcons.shieldCheck,
                    color: AppColors.purple,
                  ),
                  StatData(
                    '${overview.inactiveAccounts}',
                    'Deactivated by admin',
                    AppIcons.lock,
                    color: AppColors.amber,
                  ),
                  StatData(
                    '${overview.deletedAccounts}',
                    'Deleted by owner',
                    AppIcons.userX,
                    color: AppColors.red,
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SurfaceCard(
                color: demo ? context.colors.amberSoft : context.colors.panel,
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SwitchListTile.adaptive(
                        key: const Key('demo-switch'),
                        contentPadding: EdgeInsets.zero,
                        secondary: SoftIcon(
                          icon: AppIcons.science,
                          color: demo ? AppColors.amber : context.colors.muted,
                          size: 42,
                        ),
                        title: const Text(
                          'Demo shortcuts',
                          style: TextStyle(fontWeight: FontWeight.w900),
                        ),
                        subtitle: Text(
                          demo
                              ? 'ON — collectors see Demo buttons for arrival, '
                                    'early start, visit problems and handover. '
                                    'Approved Smart Bin test accounts can run '
                                    'test deposits with normal wallet points. Turn off before real use.'
                              : 'Off — arrival needs GPS within 200 m, pickups '
                                    'start on their date and handover needs '
                                    'the customer\'s code. Smart Bin demo actions are off.',
                        ),
                        value: demo,
                        onChanged: _savingDemo ? null : _setDemo,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              SurfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Access policy',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 10),
                    const _PolicyLine(
                      AppIcons.shieldCheck,
                      'Every table uses row-level security; staff actions go '
                      'through checked server functions.',
                    ),
                    const _PolicyLine(
                      AppIcons.lockTimer,
                      'Phones stay signed in while EcoCycle is used. After no '
                      'use for 30 days (customers and collectors) or 7 days '
                      '(admins), the app signs out.',
                    ),
                    const _PolicyLine(
                      AppIcons.key,
                      'Passwords are stored only by Supabase Auth, never in '
                      'EcoCycle tables.',
                    ),
                    _PolicyLine(
                      AppIcons.idCard,
                      overview.withoutPrivacyConsent == 0
                          ? 'Every active account accepted the current privacy '
                                'notice.'
                          : '${overview.withoutPrivacyConsent} active '
                                '${overview.withoutPrivacyConsent == 1 ? 'account has' : 'accounts have'} '
                                'not accepted the privacy notice yet; they are '
                                'asked at next sign-in.',
                    ),
                  ],
                ),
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
                        'Recent sign-in activity',
                        subtitle: 'Last 40 events across all accounts.',
                      ),
                      Divider(height: 1, color: context.colors.line),
                      if (overview.recentActivity.isEmpty)
                        const AdminPanelMessage('No sign-in activity yet.')
                      else
                        HistoryPreview(
                          items: overview.recentActivity,
                          itemBuilder: (event) => ListTile(
                            dense: true,
                            leading: Icon(
                              event.event == 'logout'
                                  ? AppIcons.logOut
                                  : AppIcons.logIn,
                              color: context.colors.muted,
                            ),
                            title: Text(
                              '${event.name} · ${event.eventLabel}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              '${accountRoles[event.role] ?? event.role}'
                              '${event.email == null ? '' : ' · ${event.email}'}',
                            ),
                            trailing: Text(
                              formatDayTime(event.createdAt),
                              style: TextStyle(
                                color: context.colors.muted,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ],
  );
}

class _PolicyLine extends StatelessWidget {
  const _PolicyLine(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: context.colors.green),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(height: 1.35))),
      ],
    ),
  );
}
