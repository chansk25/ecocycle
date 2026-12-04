import '../../widgets/history_preview.dart';
import 'package:flutter/material.dart';
import '../../theme/app_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/smart_bin_demo_data.dart';
import '../../models/smart_bin_disposal_data.dart';
import '../../services/smart_bin_demo_controller.dart';
import '../../services/smart_bin_demo_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_confirmation.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_notice.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/qr_code_view.dart';
import '../../widgets/disposal_presentation.dart';
import '../../widgets/smart_bin_status.dart';
import 'rewards_page.dart';

class SmartBinDemoPage extends StatefulWidget {
  const SmartBinDemoPage({super.key, this.store, this.adminView = false});
  final bool adminView;
  final SmartBinDemoStore? store;
  @override
  State<SmartBinDemoPage> createState() => _SmartBinDemoPageState();
}

class _SmartBinDemoPageState extends State<SmartBinDemoPage> {
  late final SmartBinDemoController demo;
  final email = TextEditingController();
  String? bin, rule, _owner;
  String item = 'usb_cable';
  bool _prompt = false, _showQrActivity = false;
  @override
  void initState() {
    super.initState();
    demo = SmartBinDemoController(
      widget.store ?? SupabaseSmartBinDemoStore(Supabase.instance.client),
    );
    _owner = demo.store.userId;
    demo.addListener(_accountChanged);
  }

  void _accountChanged() {
    if (_owner == demo.store.userId) return;
    _owner = demo.store.userId;
    email.clear();
    bin = rule = null;
    item = 'usb_cable';
    _showQrActivity = false;
  }

  @override
  void dispose() {
    demo.removeListener(_accountChanged);
    demo.dispose();
    email.dispose();
    super.dispose();
  }

  Future<bool> _confirm(
    String title,
    String target,
    String message,
    String label, {
    bool destructive = false,
  }) async {
    if (_prompt || demo.busy || demo.loading) return false;
    final owner = demo.store.userId;
    final session = demo.data?.session?.qrSessionId;
    final customer = demo.data?.customerId;
    bool available() =>
        mounted &&
        owner != null &&
        owner == demo.store.userId &&
        !demo.busy &&
        demo.data != null &&
        demo.data?.customerId == customer &&
        demo.data?.session?.qrSessionId == session &&
        demo.data!.enabled &&
        demo.data!.allowed;
    _prompt = true;
    try {
      return await showEcoConfirmation(
                context: context,
                title: title,
                target: target,
                message: message,
                confirmLabel: label,
                destructive: destructive,
                changes: demo,
                canConfirm: available,
              ) ==
              true &&
          available();
    } finally {
      _prompt = false;
    }
  }

  Future<void> _step(
    String action,
    Map<String, dynamic> params,
    String message,
  ) async {
    final owner = demo.store.userId;
    final done = await demo.step(action, params);
    if (!mounted || owner != demo.store.userId) return;
    await AppNotice.show(
      context,
      done ? message : demo.error ?? 'Please reload.',
      title: done
          ? switch (action) {
              'create' => 'Demo QR generated successfully!',
              'scan' => 'Demo QR scanned successfully!',
              'deposit' => 'Demo deposit recorded successfully!',
              'result' =>
                params['p_result'] == 'accepted'
                    ? 'Demo item accepted successfully!'
                    : 'Demo item rejected successfully!',
              'cancel' => 'Demo QR cancelled successfully!',
              'reset' => 'Demo reset successfully!',
              _ => 'Demo completed successfully!',
            }
          : switch (action) {
              'create' => 'Demo QR generation unsuccessful',
              'scan' => 'Demo QR scan unsuccessful',
              'deposit' => 'Demo deposit unsuccessful',
              'result' => 'Demo result unsuccessful',
              'cancel' => 'Demo QR cancellation unsuccessful',
              'reset' => 'Demo reset unsuccessful',
              _ => 'Demo action unsuccessful',
            },
      kind: done ? NoticeKind.success : NoticeKind.error,
    );
  }

  Future<void> _access(String address, bool enabled) async {
    final owner = demo.store.userId;
    if (address.trim().isEmpty || _prompt || demo.busy || demo.loading) return;
    _prompt = true;
    bool available() =>
        mounted &&
        owner != null &&
        owner == demo.store.userId &&
        demo.data?.isAdmin == true &&
        !demo.busy;
    bool yes = false;
    try {
      yes =
          await showEcoConfirmation(
            context: context,
            title: enabled ? 'Approve test account?' : 'Revoke demo access?',
            target: address.trim(),
            message: enabled
                ? 'Allow this customer to skip hardware checks? Disposals will be saved normally, and accepted items can earn redeemable reward points.'
                : 'Stop this customer from running Smart Bin demos? Existing demo records will remain.',
            confirmLabel: enabled ? 'Confirm approval' : 'Confirm revocation',
            destructive: !enabled,
            canConfirm: available,
            changes: demo,
          ) ==
          true;
    } finally {
      _prompt = false;
    }
    if (!yes || !available()) return;
    final done = await demo.access(address, enabled);
    if (!mounted || owner != demo.store.userId) return;
    if (done) email.clear();
    await AppNotice.show(
      context,
      done ? 'Test account access updated.' : demo.error ?? 'Please reload.',
      title: done
          ? enabled
                ? 'Demo access approved successfully!'
                : 'Demo access revoked successfully!'
          : 'Access update unsuccessful',
      kind: done ? NoticeKind.success : NoticeKind.error,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Smart Bin demo')),
    body: AnimatedBuilder(
      animation: demo,
      builder: (context, _) {
        final data = demo.data;
        return AppPage(
          onRefresh: !widget.adminView && data?.isAdmin != true
              ? () async {
                  if (!demo.loading && !demo.busy) await demo.refresh();
                }
              : null,
          maxWidth: data?.isAdmin == true ? 1240 : 390,
          padding: data?.isAdmin == true
              ? const EdgeInsets.fromLTRB(26, 25, 26, 36)
              : const EdgeInsets.fromLTRB(20, 18, 20, 30),
          children: [
            if (data?.isAdmin == true)
              Row(
                children: [
                  const Expanded(
                    child: AdminHeader(
                      title: 'Demo access',
                      subtitle: 'Approve customers to skip hardware checks',
                      owner: 'Demo',
                    ),
                  ),
                  IconButton(
                    tooltip: 'Reload demo',
                    onPressed: demo.busy || demo.loading
                        ? null
                        : () => demo.refresh(),
                    icon: demo.loading
                        ? const AppLoadingIndicator(size: 22)
                        : const Icon(Icons.refresh),
                  ),
                ],
              )
            else ...[
              DisposalPageHeader(
                loading: demo.busy || demo.loading,
                reloadTooltip: 'Reload demo',
                onRefresh: () => demo.refresh(),
              ),
              const SizedBox(height: 18),
              DisposalProgress(
                current: data?.session?.sessionStatus == 'used'
                    ? 2
                    : data?.session?.usableAt(demo.now) == true
                    ? 1
                    : 0,
              ),
            ],
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: context.colors.amberSoft,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(
                  color: context.colors.amber.withValues(alpha: .2),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.science_outlined,
                    color: context.colors.amber,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Demo mode',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                        SizedBox(height: 3),
                        Text(
                          'Hardware checks are skipped. Records are saved in normal Disposals and QR activity. Accepted items earn points in your reward wallet.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (demo.busy) const LinearProgressIndicator(),
            if (demo.error != null) ...[
              Text(
                demo.error!,
                key: const Key('smart-bin-demo-error'),
                style: TextStyle(color: context.colors.red),
              ),
              TextButton(
                onPressed: demo.busy || demo.loading
                    ? null
                    : () => demo.refresh(),
                child: const Text('Reload'),
              ),
            ],
            if (data == null && demo.loading)
              const Center(child: AppLoadingIndicator()),
            if (data != null) ...[
              if (!data.connected)
                const SurfaceCard(
                  child: Text(
                    'The connected demo update is not installed yet. Ask the administrator to install it before continuing.',
                  ),
                )
              else if (!data.itemTypeRewards && !data.isAdmin)
                const SurfaceCard(
                  child: Text(
                    'The item-type reward update is not installed yet. Ask the administrator to install it before continuing.',
                  ),
                )
              else ...[
                if (!data.enabled)
                  const SurfaceCard(
                    child: Text(
                      'Demo shortcuts are off. An administrator can turn them on in Admin → Security.',
                    ),
                  ),
                if (data.isAdmin)
                  ..._admin(data)
                else if (!data.allowed)
                  const SurfaceCard(
                    child: Text(
                      'Ask an administrator to approve your customer email under Disposals → Demo access.',
                    ),
                  )
                else if (data.enabled)
                  ..._customer(data),
                if (data.canUse) ..._history(data),
              ],
            ],
          ],
        );
      },
    ),
  );

  List<Widget> _admin(SmartBinDemoData data) {
    final selected = data.accounts
        .where((a) => a['customer_id'] == data.customerId)
        .firstOrNull;
    return [
      const SizedBox(height: 16),
      SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Test accounts',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            const Text(
              'Approve an existing customer email for hardware shortcuts. Saved records appear in the normal Disposals and QR activity lists.',
            ),
            const SizedBox(height: 14),
            TextField(
              controller: email,
              enabled: !demo.busy,
              keyboardType: TextInputType.emailAddress,
              maxLength: 254,
              decoration: const InputDecoration(
                labelText: 'Test customer email',
              ),
            ),
            FilledButton(
              onPressed: demo.busy || demo.loading
                  ? null
                  : () => _access(email.text, true),
              child: const Text('Approve test account'),
            ),
            if (data.accounts.isNotEmpty) ...[
              const SizedBox(height: 18),
              ecoSelectField<String>(
                context,
                key: ValueKey('demo-customer-${data.customerId}'),
                initialValue: data.customerId,
                decoration: const InputDecoration(
                  labelText: 'View test account',
                ),
                items: [
                  for (final a in data.accounts)
                    DropdownMenuItem(
                      value: a['customer_id'] as String,
                      child: Text(
                        '${a['name']} · ${a['enabled'] == true ? 'Approved' : 'Revoked'}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: demo.busy || demo.loading
                    ? null
                    : (value) {
                        if (value != null) demo.refresh(customerId: value);
                      },
              ),
              if (selected != null) ...[
                const SizedBox(height: 10),
                Text(selected['email'] as String),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: demo.busy || demo.loading
                      ? null
                      : () => _access(
                          selected['email'] as String,
                          selected['enabled'] != true,
                        ),
                  child: Text(
                    selected['enabled'] == true
                        ? 'Revoke demo access'
                        : 'Approve demo access',
                  ),
                ),
              ],
            ] else
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: Text('No test accounts approved yet.'),
              ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _customer(SmartBinDemoData data) {
    final s = data.session;
    final usable = s?.usableAt(demo.now) == true;
    final eligible = data.bins
        .where(
          (b) =>
              ['normal', 'almost_full'].contains(b['status']) &&
              (b['fill_level'] as num) < 90,
        )
        .toList();
    final preferred = bin ?? s?.binCode;
    final selected = eligible.any((b) => b['bin_code'] == preferred)
        ? preferred
        : eligible.firstOrNull?['bin_code'] as String?;
    final selectedBin = data.bins
        .where((b) => b['bin_code'] == selected)
        .firstOrNull;
    final current = data.records
        .where((r) => r.qrSessionId == s?.qrSessionId)
        .firstOrNull;
    final open =
        s?.sessionStatus == 'used' &&
        s?.closedAt == null &&
        (s?.evidenceDeadline?.isAfter(demo.now) ?? false);
    final pending = current?.disposalStatus == 'pending';
    final params = <String, dynamic>{'p_session_id': s?.qrSessionId};
    final rules = data.rules.where((r) => r['item_category'] == item).toList();
    final selectedRule = rules.any((r) => r['rule_id'] == rule)
        ? rule
        : rules.firstOrNull?['rule_id'] as String?;
    final disabled = demo.busy || demo.loading;
    return [
      const SizedBox(height: 16),
      SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'YOUR SMART BIN',
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 1.3,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 14),
            ecoSelectField<String>(
              context,
              key: ValueKey('demo-bin-$selected'),
              initialValue: selected,
              hint: const Text('Select Smart Bin'),
              decoration: const InputDecoration(),
              items: [
                for (final b in eligible)
                  DropdownMenuItem(
                    value: b['bin_code'] as String,
                    child: Text(
                      '${b['bin_code']} · ${b['location_name']}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: disabled || usable || open || pending
                  ? null
                  : (value) => setState(() => bin = value),
            ),
            if (eligible.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'No current Normal or Almost full bin has space. Update a test bin first.',
                ),
              ),
            if (selectedBin != null) ...[
              const SizedBox(height: 12),
              Container(
                key: const ValueKey('demo-bin-summary'),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: context.colors.field,
                  border: Border.all(color: context.colors.lineSoft),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Bin details',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: StatusBadge(
                              smartBinStatusLabel(
                                selectedBin['status'] as String,
                              ),
                              color: selectedBin['status'] == 'almost_full'
                                  ? AppColors.amber
                                  : AppColors.green,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Divider(height: 20, color: context.colors.lineSoft),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Fill level',
                            style: TextStyle(
                              color: context.colors.muted,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        Text(
                          '${(selectedBin['fill_level'] as num).toStringAsFixed(0)}%',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 14),
      SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!usable || demo.payload == null)
              DisposalGuidance(
                icon: current != null
                    ? Icons.inventory_2_outlined
                    : open
                    ? Icons.qr_code_scanner
                    : Icons.qr_code_2,
                title: current != null
                    ? 'Deposit recorded'
                    : open
                    ? 'QR scanned'
                    : 'Generate a disposal QR',
                message: current != null
                    ? current.statusLabel
                    : open
                    ? 'The demo scan is complete. Deposit an item using the demo controls below.'
                    : 'Choose a Smart Bin and generate a temporary demo QR.',
                warning: false,
              ),
            const SizedBox(height: 12),
            if (usable && demo.payload != null) ...[
              const Text(
                'Show this to the demo scanner',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              Center(
                child: ColoredBox(
                  color: Colors.white,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: QrCodeView(data: demo.payload!),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Center(
                child: StatusBadge(
                  'Valid ${s!.expiredAt.difference(demo.now).inSeconds.clamp(0, 120) ~/ 60}:${(s.expiredAt.difference(demo.now).inSeconds.clamp(0, 120) % 60).toString().padLeft(2, '0')}',
                  color: AppColors.green,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Demo QR for ${s.binCode}. Use the scan button below.',
                style: TextStyle(color: context.colors.muted, fontSize: 12),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: disabled || selected == null || open || pending
                  ? null
                  : () async {
                      if (usable &&
                          !await _confirm(
                            'Refresh demo QR?',
                            s!.binCode,
                            'Replace this demo QR? Its old code will stop working.',
                            'Confirm refresh',
                          )) {
                        return;
                      }
                      await _step('create', {
                        ...params,
                        'p_bin_code': selected,
                      }, 'Demo QR generated.');
                    },
              child: Text(usable ? 'Refresh demo QR' : 'Generate demo QR'),
            ),
            if (usable)
              OutlinedButton(
                onPressed: disabled
                    ? null
                    : () async {
                        if (await _confirm(
                          'Cancel demo QR?',
                          s!.binCode,
                          'This demo QR will stop working.',
                          'Confirm cancellation',
                          destructive: true,
                        )) {
                          await _step('cancel', params, 'Demo QR cancelled.');
                        }
                      },
                child: const Text('Cancel demo QR'),
              ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Demo controls',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            const Text(
              'Use these in place of the bin scanner and deposit sensor.',
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: disabled || !usable || demo.payload == null
                  ? null
                  : () => _step('scan', {
                      ...params,
                      'p_qr_payload': demo.payload,
                    }, 'Demo QR scanned. You can now deposit an item.'),
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Demo: Scan QR'),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: disabled || !open
                  ? null
                  : () async {
                      if (await _confirm(
                        'Record demo deposit?',
                        s!.binCode,
                        'Create a pending demo disposal for this scanned QR?',
                        'Confirm deposit',
                      )) {
                        await _step(
                          'deposit',
                          params,
                          'Demo deposit recorded. It is waiting for a recognition result.',
                        );
                      }
                    },
              icon: const Icon(Icons.inventory_2_outlined),
              label: const Text('Demo: Deposit item'),
            ),
            if (s != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  current != null
                      ? 'Disposal: ${current.statusLabel}'
                      : s.labelAt(demo.now),
                ),
              ),
          ],
        ),
      ),
      if (pending) ...[
        const SizedBox(height: 16),
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Demo recognition result',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              const Text(
                'Choose a simulated item type. Accepted items earn the points set in the matching reward rule.',
              ),
              const SizedBox(height: 14),
              ecoSelectField<String>(
                context,
                initialValue: item,
                decoration: const InputDecoration(labelText: 'Demo item'),
                items: [
                  for (final option in smartBinDemoItems.entries)
                    DropdownMenuItem(
                      value: option.key,
                      child: Text(option.value),
                    ),
                ],
                onChanged: disabled
                    ? null
                    : (value) => setState(() {
                        item = value!;
                        rule = null;
                      }),
              ),
              const SizedBox(height: 14),
              ecoSelectField<String>(
                context,
                key: ValueKey('demo-rule-$item-$selectedRule'),
                initialValue: selectedRule,
                decoration: const InputDecoration(
                  labelText: 'Active Smart Bin reward rule',
                ),
                items: [
                  for (final r in rules)
                    DropdownMenuItem(
                      value: r['rule_id'] as String,
                      child: Text(
                        '${r['rule_key']} v${r['version']}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: disabled
                    ? null
                    : (value) => setState(() => rule = value),
              ),
              const SizedBox(height: 8),
              Text(
                selectedRule == null
                    ? 'No active rule for this item. Ask an administrator to configure Smart Bin rates under Rewards before accepting.'
                    : 'Acceptance credits your normal reward wallet using this active rule. These points can be redeemed.',
              ),
              const SizedBox(height: 12),
              for (final result in ['accepted', 'rejected']) ...[
                FilledButton(
                  onPressed:
                      disabled || (result == 'accepted' && selectedRule == null)
                      ? null
                      : () async {
                          if (!await _confirm(
                            result == 'accepted'
                                ? 'Accept demo item?'
                                : 'Reject demo item?',
                            smartBinDemoItems[item]!,
                            result == 'accepted'
                                ? 'Accept this test disposal and credit your normal reward wallet? It will appear in the regular admin list.'
                                : 'Reject this demo disposal? No points will be awarded.',
                            result == 'accepted'
                                ? 'Confirm acceptance'
                                : 'Confirm rejection',
                          )) {
                            return;
                          }
                          await _step(
                            'result',
                            {
                              ...params,
                              'p_disposal_id': current!.disposalId,
                              'p_item_type': item,
                              'p_result': result,
                              'p_rule_id': selectedRule,
                            },
                            result == 'accepted'
                                ? 'Disposal accepted. Check your normal reward wallet for the calculated points.'
                                : 'Demo disposal rejected. No points awarded.',
                          );
                        },
                  child: Text(
                    result == 'accepted'
                        ? 'Demo: Accept item'
                        : 'Demo: Reject item',
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      ],
      const SizedBox(height: 16),
      if (usable || open || pending)
        OutlinedButton(
          onPressed: disabled || s == null
              ? null
              : () async {
                  if (await _confirm(
                    'End demo attempt?',
                    'Smart Bin demo',
                    'Close this attempt? A pending item will be marked Rejected. Saved records and earned points will be kept.',
                    'Confirm end',
                    destructive: true,
                  )) {
                    await _step(
                      'reset',
                      params,
                      'Demo attempt ended. Saved records and earned points were kept.',
                    );
                  }
                },
          child: const Text('End demo attempt'),
        ),
    ];
  }

  List<Widget> _history(SmartBinDemoData data) => [
    const SizedBox(height: 20),
    SurfaceCard(
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: context.accentSoft,
            child: Icon(Icons.stars_outlined, color: context.accent),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Reward wallet',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  '${data.wallet?.totalPoints ?? 0} points',
                  style: TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w900,
                    color: context.accent,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Your normal wallet balance, including redeemable points.',
                  style: TextStyle(color: context.colors.muted, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    const SizedBox(height: 10),
    OutlinedButton.icon(
      onPressed: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: AppBar(
              leading: const BackButton(),
              title: const Text('Rewards'),
            ),
            body: const SafeArea(child: RewardsPage()),
          ),
        ),
      ),
      icon: const Icon(Icons.stars_outlined),
      label: const Text('View rewards'),
    ),
    const SizedBox(height: 20),
    Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        ChoiceChip(
          label: const Text('Disposal records'),
          selected: !_showQrActivity,
          onSelected: (_) => setState(() => _showQrActivity = false),
        ),
        ChoiceChip(
          label: const Text('QR activity'),
          selected: _showQrActivity,
          onSelected: (_) => setState(() => _showQrActivity = true),
        ),
      ],
    ),
    const SizedBox(height: 16),
    if (_showQrActivity) ..._qrActivity(data) else ..._disposalHistory(data),
  ];

  List<Widget> _disposalHistory(SmartBinDemoData data) => [
    const Text(
      'Disposal history',
      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
    ),
    const SizedBox(height: 12),
    if (data.recordRows.length >= 25)
      Text(
        'Latest 25 demo disposals',
        style: TextStyle(color: context.colors.muted),
      ),
    if (data.records.isEmpty)
      SurfaceCard(
        child: Column(
          children: [
            Icon(Icons.history, size: 28, color: context.colors.muted),
            const SizedBox(height: 10),
            const Text(
              'Your recycling story starts here',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 5),
            Text(
              'No demo deposits yet.',
              style: TextStyle(color: context.colors.muted, fontSize: 12),
            ),
          ],
        ),
      ),
    HistoryPreview(
      key: ValueKey(data.customerId),
      items: data.recordRows,
      spacing: 12,
      itemBuilder: _demoRecord,
    ),
    if (data.transactions.isNotEmpty) ...[
      const SizedBox(height: 8),
      const Text(
        'Reward activity from demo disposals',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 12),
      if (data.transactions.length >= 25)
        Text(
          'Latest 25 demo transactions',
          style: TextStyle(color: context.colors.muted),
        ),
      HistoryPreview(
        key: ValueKey(('points', data.customerId)),
        items: data.transactions,
        spacing: 10,
        itemBuilder: (tx) => SurfaceCard(
          child: Row(
            children: [
              Icon(Icons.add_circle_outline, color: context.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${tx.points > 0 ? '+' : ''}${tx.points} points',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      'Balance ${tx.balanceAfter} · ${_demoTime(tx.createdAt)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  ];

  String _qrStatus(SmartBinDemoData data, DisposalQrSession session) {
    if (session.sessionStatus == 'active') {
      return session.usableAt(demo.now) ? 'Waiting for scan' : 'Expired';
    }
    if (session.sessionStatus == 'used') {
      if (data.records.any(
        (record) => record.qrSessionId == session.qrSessionId,
      )) {
        return 'Deposit recorded';
      }
      if (session.closedAt != null) return 'Closed';
      if (session.evidenceDeadline?.isAfter(demo.now) != true) {
        return 'Deposit time ended';
      }
      return 'Scanned · waiting for deposit';
    }
    if (session.failureReason == 'cancelled') return 'Cancelled';
    if (session.failureReason == 'replaced') return 'Replaced';
    return session.sessionStatus == 'expired' ? 'Expired' : 'Closed';
  }

  List<Widget> _qrActivity(SmartBinDemoData data) {
    final session = data.session;
    final active = session?.usableAt(demo.now) == true;
    return [
      const Text(
        'QR activity',
        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 4),
      Text(
        'Latest demo QR. Full history is saved in the normal admin QR activity list.',
        style: TextStyle(color: context.colors.muted, fontSize: 12),
      ),
      const SizedBox(height: 12),
      if (session == null)
        const SurfaceCard(child: Text('No demo QR activity yet.'))
      else
        SurfaceCard(
          key: const ValueKey('demo-qr-activity-card'),
          padding: EdgeInsets.zero,
          child: Material(
            type: MaterialType.transparency,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              shape: const RoundedRectangleBorder(),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 12,
              ),
              leading: Icon(Icons.qr_code, color: context.accent),
              title: Text(
                session.binCode,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Created ${_demoTime(session.createdAt)}',
                      style: TextStyle(
                        color: context.colors.muted,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 8),
                    StatusBadge(
                      _qrStatus(data, session),
                      color: active
                          ? AppColors.green
                          : session.sessionStatus == 'used'
                          ? AppColors.blue
                          : AppColors.muted,
                    ),
                  ],
                ),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _qrDetails(data.customerId, session.qrSessionId),
            ),
          ),
        ),
    ];
  }

  Future<void> _qrDetails(String? customerId, String sessionId) async {
    final owner = demo.store.userId;
    await showEcoDialog<void>(
      context: context,
      builder: (_) => AnimatedBuilder(
        animation: demo,
        builder: (context, _) {
          final data = demo.data;
          final session = data?.session;
          final allowed =
              owner != null &&
              owner == demo.store.userId &&
              data != null &&
              data.customerId == customerId &&
              (data.isAdmin || data.canUse) &&
              session?.qrSessionId == sessionId;
          return EcoDialog(
            title: const Text('Demo QR activity details'),
            scrollable: true,
            content: SizedBox(
              width: 420,
              child: allowed
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        EcoConfirmationTarget(
                          title: session!.binCode,
                          subtitle: _qrStatus(data, session),
                        ),
                        const SizedBox(height: 16),
                        for (final field in <(String, String)>[
                          ('QR activity ID', session.qrSessionId),
                          ('Created at', _demoTime(session.createdAt)),
                          ('Expires at', _demoTime(session.expiredAt)),
                          if (session.verifiedAt != null)
                            ('Scanned at', _demoTime(session.verifiedAt!)),
                          if (session.evidenceDeadline != null)
                            (
                              'Deposit deadline',
                              _demoTime(session.evidenceDeadline!),
                            ),
                          if (session.closedAt != null)
                            ('Closed at', _demoTime(session.closedAt!)),
                        ])
                          InfoRow(
                            label: field.$1,
                            value: field.$2,
                            selectable: true,
                          ),
                        const Text(
                          'Demo QR activity only. No hardware scan is confirmed.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ],
                    )
                  : const Text(
                      'This demo QR or your access changed. Close this window and reload.',
                    ),
            ),
          );
        },
      ),
    );
  }

  Widget _demoRecord(Map<String, dynamic> row) {
    final status = row['disposal_status'] as String;
    final tone = status == 'accepted'
        ? AppColors.green
        : status == 'rejected'
        ? AppColors.red
        : AppColors.amber;
    final label = status == 'pending'
        ? 'Pending verification'
        : status == 'accepted'
        ? 'Accepted'
        : 'Rejected';
    return SurfaceCard(
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          shape: const RoundedRectangleBorder(),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 12,
          ),
          leading: Icon(
            smartBinItemIcon(row['item_type'] as String?),
            color: context.accent,
          ),
          title: Text(
            smartBinDemoItems[row['item_type']] ?? 'Awaiting item recognition',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${row['bin_code']} · ${_demoTime(DateTime.parse(row['disposed_at'] as String))}',
                  style: TextStyle(fontSize: 12, color: context.colors.muted),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusBadge(label, color: tone),
                    Text(
                      (row['demo_points'] as num? ?? 0) > 0
                          ? '+${row['demo_points']} points'
                          : 'No points awarded',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _demoDetails(row),
        ),
      ),
    );
  }

  Future<void> _demoDetails(Map<String, dynamic> row) async {
    final owner = demo.store.userId;
    await showEcoDialog<void>(
      context: context,
      builder: (_) => AnimatedBuilder(
        animation: demo,
        builder: (context, _) {
          final allowed =
              owner != null &&
              owner == demo.store.userId &&
              demo.data != null &&
              (demo.data!.isAdmin || demo.data!.canUse);
          return EcoDialog(
            title: const Text('Demo disposal details'),
            scrollable: true,
            content: SizedBox(
              width: 420,
              child: allowed
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        EcoConfirmationTarget(
                          title:
                              smartBinDemoItems[row['item_type']] ??
                              'Awaiting item recognition',
                          subtitle: row['bin_code'] as String,
                        ),
                        const SizedBox(height: 16),
                        InfoRow(
                          label: 'Result',
                          value: switch (row['disposal_status']) {
                            'pending' => 'Pending verification',
                            'accepted' => 'Accepted',
                            _ => 'Rejected',
                          },
                        ),
                        InfoRow(
                          label: 'Reward',
                          value: "${row['demo_points'] ?? 0} points",
                        ),
                        InfoRow(
                          label: 'Recorded',
                          value: _demoTime(
                            DateTime.parse(row['disposed_at'] as String),
                          ),
                        ),
                        const Divider(height: 24),
                        InfoRow(
                          label: 'Demo disposal ID',
                          value: row['disposal_id'] as String,
                          selectable: true,
                        ),
                        const SizedBox(height: 12),
                        InfoRow(
                          label: 'Demo QR activity ID',
                          value: row['qr_session_id'] as String,
                          selectable: true,
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Hardware was skipped. This record is saved in normal Disposals; any points shown are in the normal reward wallet.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ],
                    )
                  : const Text(
                      'Your demo access changed. Close this window and reload.',
                    ),
            ),
          );
        },
      ),
    );
  }
}

String _demoTime(DateTime value) {
  final date = value.toLocal();
  String pad(int number) => number.toString().padLeft(2, '0');
  return '${pad(date.day)}/${pad(date.month)}/${date.year} ${pad(date.hour)}:${pad(date.minute)}';
}
