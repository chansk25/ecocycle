import 'dart:async';
import 'package:flutter/material.dart';
import '../../models/service_flow_data.dart' show formatDayTime;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/reward_data.dart';
import '../../services/reward_store.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_notice.dart';
import '../../widgets/app_widgets.dart';
import '../customer/rewards_page.dart';
import 'admin_reward_offers_page.dart';

class AdminRewardsPage extends StatefulWidget {
  const AdminRewardsPage({super.key, this.store});
  final RewardStore? store;
  @override
  State<AdminRewardsPage> createState() => _AdminRewardsPageState();
}

class _AdminRewardsPageState extends State<AdminRewardsPage> {
  late final RewardStore store;
  late final StreamSubscription<String?> auth;
  List<RewardAccount> accounts = [];
  List<RewardRule> rules = [];
  bool loading = false, moreAccounts = false, moreRules = false;
  String? error, owner;
  int epoch = 0;
  @override
  void initState() {
    super.initState();
    store = widget.store ?? SupabaseRewardStore(Supabase.instance.client);
    owner = store.userId;
    auth = store.accountChanges.listen((id) {
      if (owner == id) return;
      owner = id;
      epoch++;
      setState(() {
        accounts = [];
        rules = [];
        loading = false;
        moreAccounts = false;
        moreRules = false;
        error = null;
      });
      load();
    });
    load();
  }

  @override
  void dispose() {
    epoch++;
    auth.cancel();
    super.dispose();
  }

  Future<void> load({bool nextAccounts = false, bool nextRules = false}) async {
    if (loading) return;
    final request = ++epoch;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final a = nextRules
          ? null
          : await store.accounts(
              after: nextAccounts ? accounts.last.rewardAccountId : null,
            );
      final r = nextAccounts
          ? null
          : await store.rules(before: nextRules ? rules.last : null);
      if (!mounted || request != epoch) return;
      setState(() {
        if (a != null) {
          accounts = nextAccounts ? [...accounts, ...a.rows] : a.rows;
          moreAccounts = a.hasMore;
        }
        if (r != null) {
          rules = nextRules ? [...rules, ...r.rows] : r.rows;
          moreRules = r.hasMore;
        }
      });
    } catch (e) {
      if (mounted && request == epoch) {
        setState(() => error = rewardErrorMessage(e));
      }
    }
    if (mounted && request == epoch) setState(() => loading = false);
  }

  Future<void> edit([RewardRule? rule]) async {
    final requestOwner = store.userId;
    final data = await showEcoDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _RuleDialog(rule: rule),
    );
    if (data == null || !mounted || store.userId != requestOwner) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      await store.createRule(data);
    } catch (e) {
      if (mounted) setState(() => error = rewardErrorMessage(e));
    }
    if (!mounted) return;
    setState(() => loading = false);
    if (error == null) await load();
  }

  Future<void> publish(RewardRule rule) async {
    final requestOwner = store.userId;
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          rule.isActive ? 'Deactivate this rule?' : 'Publish this rule?',
        ),
        content: Text(
          rule.isActive
              ? 'Past transactions keep their original rule version.'
              : 'Publish only after the category, rates and cap have been approved. Publishing a rule does not enable automatic point awards.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || requestOwner != store.userId) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      await store.setRuleActive(rule.ruleId, !rule.isActive);
    } catch (e) {
      if (mounted) setState(() => error = rewardErrorMessage(e));
    }
    if (!mounted) return;
    setState(() => loading = false);
    if (error == null) await load();
  }

  @override
  Widget build(BuildContext context) => AppPage(
    maxWidth: 1100,
    children: [
      ScreenTitle(
        title: 'Rewards',
        subtitle: 'Shared customer wallets and reward rules',
        trailing: IconButton(
          tooltip: 'Refresh rewards',
          onPressed: loading ? null : load,
          icon: loading
              ? const AppLoadingIndicator()
              : const Icon(Icons.refresh),
        ),
      ),
      const SizedBox(height: 16),
      const SurfaceCard(
        child: Text(
          'Foundation phase: automatic awards, redemption and manual balance adjustments are not enabled. New rule versions start inactive.',
        ),
      ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      const SizedBox(height: 20),
      OutlinedButton.icon(
        onPressed: loading
            ? null
            : () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const AdminRewardOffersPage(),
                ),
              ),
        icon: const Icon(Icons.local_offer_outlined),
        label: const Text('Voucher catalogue'),
      ),
      const Text(
        'Customer wallets',
        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
      ),
      if (accounts.isEmpty && !loading && error == null)
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('No customer wallets yet.'),
        ),
      for (final account in accounts)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: SurfaceCard(
            child: Material(
              type: MaterialType.transparency,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(account.displayName),
                subtitle: Text(
                  '${account.totalPoints} points · ${account.tierLevel}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showEcoDialog<void>(
                  context: context,
                  builder: (_) =>
                      _HistoryDialog(store: store, account: account),
                ),
              ),
            ),
          ),
        ),
      if (moreAccounts)
        TextButton(
          onPressed: loading ? null : () => load(nextAccounts: true),
          child: const Text('More wallets'),
        ),
      const SizedBox(height: 24),
      Row(
        children: [
          const Expanded(
            child: Text(
              'Reward rules',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            onPressed: loading ? null : edit,
            icon: const Icon(Icons.add),
            label: const Text('New version'),
          ),
        ],
      ),
      if (rules.isEmpty && !loading && error == null)
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'No rates configured. Create an inactive version after agreeing the reward policy.',
          ),
        ),
      for (final rule in rules)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${rule.ruleKey} · v${rule.version}',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                Text(
                  '${rewardSourceLabel(rule.sourceType)} · ${rule.itemCategory}',
                ),
                Text(
                  '${rule.basePoints} base + ${rule.weightPointsPerKg} points/kg · cap ${rule.maxPoints}',
                ),
                Text(
                  'Campaign bonus: ${rule.campaignBonusPoints} · rounding: ${rule.roundingMode}',
                ),
                if (rule.campaignStartAt != null)
                  Text(
                    'Campaign: ${rule.campaignStartAt!.toLocal()} — ${rule.campaignEndAt!.toLocal()}',
                  ),
                Text(
                  'From ${formatDayTime(rule.effectiveFrom)}${rule.effectiveTo == null ? '' : ' to ${formatDayTime(rule.effectiveTo!)}'}',
                ),
                Text(rule.isActive ? 'Published' : 'Inactive'),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: loading ? null : () => edit(rule),
                      child: const Text('Copy to new version'),
                    ),
                    OutlinedButton(
                      onPressed: loading ? null : () => publish(rule),
                      child: Text(rule.isActive ? 'Deactivate' : 'Publish'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      if (moreRules)
        TextButton(
          onPressed: loading ? null : () => load(nextRules: true),
          child: const Text('More rules'),
        ),
    ],
  );
}

class _HistoryDialog extends StatefulWidget {
  const _HistoryDialog({required this.store, required this.account});
  final RewardStore store;
  final RewardAccount account;
  @override
  State<_HistoryDialog> createState() => _HistoryDialogState();
}

class _HistoryDialogState extends State<_HistoryDialog> {
  List<RewardTransaction> rows = [];
  bool loading = false, more = false, changedAccount = false;
  String? error;
  late final StreamSubscription<String?> auth;
  @override
  void initState() {
    super.initState();
    final owner = widget.store.userId;
    auth = widget.store.accountChanges.listen((id) {
      if (id != owner) {
        setState(() {
          rows = [];
          changedAccount = true;
          error = 'Account changed. Close this window.';
        });
      }
    });
    load();
  }

  @override
  void dispose() {
    auth.cancel();
    super.dispose();
  }

  Future<void> load() async {
    if (loading || changedAccount) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final page = await widget.store.history(
        widget.account.rewardAccountId,
        before: rows.isEmpty ? null : rows.last,
      );
      if (!mounted || changedAccount) return;
      setState(() {
        rows = [...rows, ...page.rows];
        more = page.hasMore;
      });
    } catch (e) {
      if (mounted && !changedAccount) {
        setState(() => error = rewardErrorMessage(e));
      }
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    constraints: const BoxConstraints.tightFor(width: 560),
    title: const Text('Wallet history'),
    content: SizedBox(
      width: 512,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error != null) Text(error!),
            if (rows.isEmpty && !loading && error == null)
              const Text('No reward transactions yet.'),
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: RewardTransactionCard(
                  transaction: row,
                  store: widget.store,
                ),
              ),
            if (loading) const AppLoadingIndicator(),
            if (!changedAccount && (more || error != null))
              TextButton(
                onPressed: loading ? null : load,
                child: Text(error == null ? 'Load more' : 'Retry'),
              ),
          ],
        ),
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}

class _RuleDialog extends StatefulWidget {
  const _RuleDialog({this.rule});
  final RewardRule? rule;
  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  final form = GlobalKey<FormState>();
  late final Map<String, TextEditingController> fields;
  late String source;
  @override
  void initState() {
    super.initState();
    final r = widget.rule;
    source = r?.sourceType ?? 'smart_bin_disposal';
    fields = {
      for (final e in <String, String>{
        'rule_key': r?.ruleKey ?? '',
        'item_category': r?.itemCategory ?? '',
        'base_points': r?.basePoints.toString() ?? '',
        'weight_points_per_kg': r?.weightPointsPerKg.toString() ?? '0',
        'max_points': r?.maxPoints.toString() ?? '',
        'campaign_bonus_points': r?.campaignBonusPoints.toString() ?? '0',
        'effective_from': '',
        'effective_to': '',
        'campaign_start_at': '',
        'campaign_end_at': '',
      }.entries)
        e.key: TextEditingController(text: e.value),
    };
  }

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  void save() {
    if (!form.currentState!.validate()) return;
    final data = <String, dynamic>{'source_type': source};
    for (final e in fields.entries) {
      final text = e.value.text.trim();
      data[e.key] = e.key.endsWith('_at') || e.key.startsWith('effective_')
          ? (text.isEmpty
                ? null
                : DateTime.parse(text).toUtc().toIso8601String())
          : e.key == 'weight_points_per_kg'
          ? double.parse(text)
          : e.key.endsWith('points')
          ? int.parse(text)
          : text;
    }
    Navigator.pop(context, data);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    constraints: const BoxConstraints.tightFor(width: 560),
    title: const Text('New inactive rule version'),
    content: SingleChildScrollView(
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Use approved values only. Dates use ISO format with a time zone, e.g. 2026-12-01T00:00:00+08:00. Optional dates may be blank. Campaign dates must both be supplied when a bonus is set.',
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: source,
              decoration: const InputDecoration(labelText: 'Reward source'),
              items: [
                for (final s in [
                  'smart_bin_disposal',
                  'home_collection',
                  'marketplace_order',
                ])
                  DropdownMenuItem(
                    value: s,
                    child: Text(
                      rewardSourceLabel(s),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (s) => setState(() => source = s!),
            ),
            for (final e in fields.entries)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: TextFormField(
                  controller: e.value,
                  decoration: InputDecoration(
                    labelText: switch (e.key) {
                      'rule_key' => 'Rule key',
                      'item_category' => 'Category key (e.g. usb_cable)',
                      'base_points' => 'Base points',
                      'weight_points_per_kg' => 'Optional points per kg',
                      'max_points' => 'Maximum points per activity',
                      'campaign_bonus_points' => 'Campaign bonus points',
                      'effective_from' => 'Effective from',
                      'effective_to' => 'Effective until (optional)',
                      'campaign_start_at' => 'Campaign start (optional)',
                      _ => 'Campaign end (optional)',
                    },
                  ),
                  validator: (value) {
                    final text = value!.trim();
                    if (e.key.endsWith('_at') ||
                        e.key.startsWith('effective_')) {
                      if (text.isEmpty && e.key != 'effective_from') {
                        return null;
                      }
                      return DateTime.tryParse(text) == null ||
                              !RegExp(r'(Z|[+-]\d\d:\d\d)$').hasMatch(text)
                          ? 'Enter an ISO date and time with time zone.'
                          : null;
                    }
                    if (e.key == 'weight_points_per_kg') {
                      final n = double.tryParse(text);
                      return n == null || !n.isFinite || n < 0
                          ? 'Enter a nonnegative rate.'
                          : null;
                    }
                    if (e.key.endsWith('points')) {
                      final n = int.tryParse(text);
                      return n == null ||
                              n < 0 ||
                              n > 2147483647 ||
                              (e.key == 'max_points' && n == 0)
                          ? 'Enter a valid whole number (cap must be positive).'
                          : null;
                    }
                    if (text.isEmpty || text.length > 100) {
                      return 'Enter 1–100 characters.';
                    }
                    if (e.key == 'item_category' &&
                        !RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(text)) {
                      return 'Use a lowercase category key.';
                    }
                    return null;
                  },
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: save, child: const Text('Save inactive version')),
    ],
  );
}
