import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../models/reward_data.dart';
import '../../services/reward_store.dart';
import '../../services/reward_voucher_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_notice.dart';
import '../../widgets/app_confirmation.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/admin_reward_rule_card.dart';
import '../../widgets/admin_reward_wallet_card.dart';
import '../customer/rewards_page.dart';
import 'admin_reward_offers_page.dart';

class AdminRewardsPage extends StatefulWidget {
  const AdminRewardsPage({super.key, this.store, this.voucherStore});
  final RewardStore? store;
  final AdminRewardOfferStore? voucherStore;
  @override
  State<AdminRewardsPage> createState() => _AdminRewardsPageState();
}

class _AdminRewardsPageState extends State<AdminRewardsPage> {
  final voucherKey = GlobalKey<AdminRewardOffersPageState>();
  late final RewardStore store;
  late final StreamSubscription<String?> auth;
  List<RewardAccount> accounts = [];
  static const walletPageSize = 5;
  final walletSearch = TextEditingController();
  List<String?> walletCursors = [null];
  int walletPage = 0, walletEpoch = 0;
  bool walletLoading = false;
  String? walletError;
  int? failedWalletPage;
  Timer? walletDebounce;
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
      walletEpoch++;
      walletDebounce?.cancel();
      walletSearch.clear();
      setState(() {
        walletPage = 0;
        walletCursors = [null];
        walletLoading = false;
        walletError = null;
        failedWalletPage = null;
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
    walletEpoch++;
    walletDebounce?.cancel();
    walletSearch.dispose();
    auth.cancel();
    super.dispose();
  }

  Future<void> load({bool nextRules = false}) async {
    if (loading) return;
    final request = ++epoch;
    setState(() {
      loading = true;
      error = null;
    });
    if (!nextRules) unawaited(loadWallets());
    try {
      final r = await store.rules(before: nextRules ? rules.last : null);
      if (!mounted || request != epoch) return;
      setState(() {
        rules = nextRules ? [...rules, ...r.rows] : r.rows;
        moreRules = r.hasMore;
      });
    } catch (e) {
      if (mounted && request == epoch) {
        setState(() => error = rewardErrorMessage(e));
      }
    }
    if (mounted && request == epoch) setState(() => loading = false);
  }

  Future<void> loadWallets({int? page}) async {
    walletDebounce?.cancel();
    final target = page ?? walletPage;
    if (target < 0 ||
        target > walletPage + 1 ||
        (target == walletPage + 1 && (!moreAccounts || accounts.isEmpty))) {
      return;
    }
    final cursor = target == walletPage + 1
        ? accounts.last.rewardAccountId
        : walletCursors[target];
    final request = ++walletEpoch;
    final requestOwner = store.userId;
    if (requestOwner == null) return;
    final query = walletSearch.text.trim();
    setState(() {
      walletLoading = true;
      walletError = null;
      failedWalletPage = null;
    });
    try {
      final result = await store.accounts(
        after: cursor,
        search: query,
        limit: walletPageSize,
      );
      if (!mounted || request != walletEpoch || requestOwner != store.userId) {
        return;
      }
      setState(() {
        accounts = result.rows.take(walletPageSize).toList();
        moreAccounts = result.hasMore;
        walletPage = target;
        walletCursors = [...walletCursors.take(target), cursor];
      });
    } catch (e) {
      if (mounted && request == walletEpoch && requestOwner == store.userId) {
        setState(() {
          walletError = rewardErrorMessage(e);
          failedWalletPage = target;
        });
      }
    }
    if (mounted && request == walletEpoch && requestOwner == store.userId) {
      setState(() => walletLoading = false);
    }
  }

  void searchWallets(String value) {
    walletDebounce?.cancel();
    walletEpoch++;
    setState(() {
      accounts = [];
      moreAccounts = false;
      walletPage = 0;
      walletCursors = [null];
      walletError = null;
      failedWalletPage = null;
      walletLoading = true;
    });
    walletDebounce = Timer(const Duration(milliseconds: 300), loadWallets);
  }

  bool _ruleDialogOpen = false;

  Future<void> edit([RewardRule? rule]) async {
    if (loading || _ruleDialogOpen) return;
    final requestOwner = store.userId;
    _ruleDialogOpen = true;
    final Map<String, dynamic>? data;
    try {
      data = await showEcoDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => _RuleDialog(
          rule: rule,
          accountChanges: store.accountChanges,
          canEdit: () => requestOwner != null && store.userId == requestOwner,
        ),
      );
    } finally {
      _ruleDialogOpen = false;
    }
    if (data == null || !mounted || store.userId != requestOwner) return;
    if (data['_action'] == 'state' && rule != null) {
      await publish(rule, discardChanges: data['_discard_changes'] == true);
      return;
    }
    if (rule?.isActive == true) {
      final confirmed = await showEcoConfirmation(
        context: context,
        title: 'Save rule changes?',
        target: rewardRuleItemLabel(rule!.itemCategory),
        subtitle: '${data['base_points']} points per accepted item',
        message:
            'Use the updated rule for future rewards? Previously awarded points stay unchanged.',
        confirmLabel: 'Confirm changes',
        canConfirm: () => mounted && store.userId == requestOwner && !loading,
      );
      if (confirmed != true || !mounted || store.userId != requestOwner) return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    String? failure;
    try {
      await store.saveRule(data, existing: rule);
    } catch (e) {
      failure = rewardErrorMessage(e);
    }
    if (!mounted || store.userId != requestOwner) return;
    setState(() {
      loading = false;
      error = failure;
    });
    if (failure == null) await load();
    if (!mounted || store.userId != requestOwner) return;
    await AppNotice.show(
      context,
      failure ??
          (rule == null
              ? 'Reward rule saved. Open Edit rule to publish it when you are ready.'
              : 'Reward rule updated. Previously awarded points are unchanged.'),
      title: failure == null
          ? (rule == null
                ? 'Rule created successfully!'
                : 'Rule updated successfully!')
          : (rule == null
                ? 'Rule creation unsuccessful'
                : 'Rule update unsuccessful'),
      kind: failure == null ? NoticeKind.success : NoticeKind.error,
    );
  }

  Future<void> publish(RewardRule rule, {bool discardChanges = false}) async {
    if (loading || _ruleDialogOpen) return;
    final requestOwner = store.userId;
    final confirmed = await showEcoConfirmation(
      context: context,
      title: rule.isActive ? 'Deactivate this rule?' : 'Publish this rule?',
      target: rewardRuleItemLabel(rule.itemCategory),
      message:
          (rule.isActive
              ? 'Stop using this rule for future rewards? Previously awarded points stay unchanged.'
              : rule.sourceType == 'smart_bin_disposal'
              ? 'Start using these points for accepted items now?'
              : 'Publish this rule using its configured dates and rates?') +
          (discardChanges
              ? ' Unsaved changes in the edit window will be discarded.'
              : ''),
      confirmLabel: rule.isActive
          ? 'Confirm deactivation'
          : 'Confirm publishing',
      destructive: rule.isActive,
      canConfirm: () => mounted && requestOwner == store.userId && !loading,
    );
    if (confirmed != true || !mounted || requestOwner != store.userId) return;
    setState(() {
      loading = true;
      error = null;
    });
    String? failure;
    try {
      await store.changeRuleState(rule, !rule.isActive);
    } catch (e) {
      failure = rewardErrorMessage(e);
    }
    if (!mounted || store.userId != requestOwner) return;
    setState(() {
      loading = false;
      error = failure;
    });
    if (failure == null) await load();
    if (!mounted || store.userId != requestOwner) return;
    await AppNotice.show(
      context,
      failure ??
          (rule.isActive
              ? 'Reward rule deactivated.'
              : 'Reward rule published.'),
      title: failure == null
          ? (rule.isActive
                ? 'Rule deactivated successfully!'
                : 'Rule published successfully!')
          : (rule.isActive
                ? 'Rule deactivation unsuccessful'
                : 'Rule publishing unsuccessful'),
      kind: failure == null ? NoticeKind.success : NoticeKind.error,
    );
  }

  Future<void> delete(RewardRule rule) async {
    if (loading || _ruleDialogOpen) return;
    final requestOwner = store.userId;
    final confirmed = await showEcoConfirmation(
      context: context,
      title: 'Delete rule?',
      target: rewardRuleItemLabel(rule.itemCategory),
      subtitle: '${rule.basePoints} points per accepted item',
      message:
          'Delete this rule? It will be removed from the list and stop awarding points. Previously awarded points stay unchanged.',
      confirmLabel: 'Confirm delete',
      destructive: true,
      canConfirm: () => mounted && requestOwner == store.userId && !loading,
    );
    if (confirmed != true || !mounted || store.userId != requestOwner) return;
    setState(() {
      loading = true;
      error = null;
    });
    String? failure;
    try {
      await store.deleteRule(rule);
    } catch (e) {
      failure = rewardErrorMessage(e);
    }
    if (!mounted || store.userId != requestOwner) return;
    setState(() {
      loading = false;
      error = failure;
    });
    if (failure == null) await load();
    if (!mounted || store.userId != requestOwner) return;
    await AppNotice.show(
      context,
      failure ??
          'Reward rule deleted. Previously awarded points are unchanged.',
      title: failure == null
          ? 'Rule deleted successfully!'
          : 'Rule deletion unsuccessful',
      kind: failure == null ? NoticeKind.success : NoticeKind.error,
    );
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
              title: 'Rewards',
              subtitle: 'Vouchers, customer points and reward rules',
              owner: 'Manage',
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Refresh rewards',
            onPressed: loading
                ? null
                : () {
                    load();
                    voucherKey.currentState?.load();
                  },
            icon: loading
                ? const AppLoadingIndicator(size: 22)
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      const SizedBox(height: 24),
      AdminRewardOffersPage(
        key: voucherKey,
        embedded: true,
        store: widget.voucherStore,
      ),
      const SizedBox(height: 24),
      const Text(
        'Customer wallets',
        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 5),
      Text(
        'Select a customer to view reward history.',
        style: TextStyle(fontSize: 13, color: context.colors.muted),
      ),
      const SizedBox(height: 12),
      TextField(
        key: const ValueKey('wallet-search'),
        controller: walletSearch,
        maxLength: 200,
        decoration: InputDecoration(
          hintText: 'Search customer name or email',
          counterText: '',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: walletSearch.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear customer search',
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    walletSearch.clear();
                    searchWallets('');
                  },
                ),
        ),
        onChanged: searchWallets,
      ),
      if (walletLoading)
        const Padding(
          padding: EdgeInsets.all(12),
          child: Center(child: AppLoadingIndicator(size: 22)),
        ),
      if (walletError != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(walletError!, style: TextStyle(color: context.colors.red)),
              TextButton(
                onPressed: walletLoading
                    ? null
                    : () => loadWallets(page: failedWalletPage),
                child: const Text('Retry wallets'),
              ),
            ],
          ),
        ),
      if (accounts.isEmpty && !walletLoading && walletError == null)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            walletSearch.text.trim().isEmpty
                ? 'No customer wallets yet.'
                : 'No customers match your search.',
          ),
        ),
      if (accounts.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: SurfaceCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) =>
                      constraints.maxWidth < 560 ||
                          MediaQuery.textScalerOf(context).scale(1) > 1.2
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.fromLTRB(20, 13, 20, 13),
                          child: DefaultTextStyle.merge(
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: context.colors.muted,
                            ),
                            child: const Row(
                              children: [
                                Expanded(child: Text('Customer')),
                                SizedBox(width: 110, child: Text('Level')),
                                SizedBox(
                                  width: 150,
                                  child: Text(
                                    'Available points',
                                    textAlign: TextAlign.right,
                                  ),
                                ),
                                SizedBox(width: 36),
                              ],
                            ),
                          ),
                        ),
                ),
                for (final (index, account) in accounts.indexed) ...[
                  if (index > 0)
                    Divider(height: 1, color: context.colors.lineSoft),
                  AdminRewardWalletCard(
                    key: ValueKey('reward-wallet-${account.rewardAccountId}'),
                    account: account,
                    onTap: walletLoading || walletError != null
                        ? null
                        : () => showEcoDialog<void>(
                            context: context,
                            builder: (_) =>
                                _HistoryDialog(store: store, account: account),
                          ),
                  ),
                ],
              ],
            ),
          ),
        ),
      const SizedBox(height: 12),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 10,
        children: [
          Text(
            'Page ${walletPage + 1}',
            style: TextStyle(fontSize: 13, color: context.colors.muted),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              OutlinedButton(
                key: const ValueKey('wallet-previous'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: walletLoading || walletPage == 0
                    ? null
                    : () => loadWallets(page: walletPage - 1),
                child: const Text('Previous'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: const ValueKey('wallet-next'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: walletLoading || walletError != null || !moreAccounts
                    ? null
                    : () => loadWallets(page: walletPage + 1),
                child: const Text('Next'),
              ),
            ],
          ),
        ],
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
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: loading ? null : edit,
            icon: const Icon(Icons.add),
            label: const Text('New rule'),
          ),
        ],
      ),
      const SizedBox(height: 12),
      SurfaceCard(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline, color: context.colors.green, size: 20),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Set points for accepted items. Publish a rule to start using it.',
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 2),
      if (rules.isEmpty && !loading && error == null)
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'No reward rules yet. Create a rule to set the points for each item type.',
          ),
        ),
      for (final rule in rules)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: AdminRewardRuleCard(
            key: ValueKey('reward-rule-${rule.ruleId}'),
            rule: rule,
            onEdit: loading ? null : () => edit(rule),
            onDelete: loading ? null : () => delete(rule),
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
  const _RuleDialog({
    this.rule,
    required this.accountChanges,
    required this.canEdit,
  });
  final RewardRule? rule;
  final Stream<String?> accountChanges;
  final bool Function() canEdit;
  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  final form = GlobalKey<FormState>();
  final _newRuleToken = const Uuid().v4();
  late final Map<String, TextEditingController> fields;
  late String source;
  late final Map<String, String> initialFields;
  late final StreamSubscription<String?> identity;
  bool get simple => source == 'smart_bin_disposal';
  @override
  void initState() {
    super.initState();
    final r = widget.rule;
    source = r?.sourceType ?? 'smart_bin_disposal';
    String date(DateTime? value) => value?.toUtc().toIso8601String() ?? '';
    fields = {
      for (final e in <String, String>{
        'rule_key': r?.ruleKey ?? '',
        'item_category': r?.itemCategory ?? 'usb_cable',
        'base_points': r?.basePoints.toString() ?? '',
        'weight_points_per_kg': r?.weightPointsPerKg.toString() ?? '0',
        'max_points': r?.maxPoints.toString() ?? '',
        'campaign_bonus_points': r?.campaignBonusPoints.toString() ?? '0',
        'effective_from': date(r?.effectiveFrom),
        'effective_to': date(r?.effectiveTo),
        'campaign_start_at': date(r?.campaignStartAt),
        'campaign_end_at': date(r?.campaignEndAt),
      }.entries)
        e.key: TextEditingController(text: e.value),
    };
    initialFields = {for (final e in fields.entries) e.key: e.value.text};
    identity = widget.accountChanges.listen((_) {
      if (mounted && !widget.canEdit()) Navigator.of(context).pop();
    });
  }

  @override
  void dispose() {
    identity.cancel();
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  void save() {
    if (!widget.canEdit()) return;
    if (!form.currentState!.validate()) return;
    final data = <String, dynamic>{'source_type': source};
    for (final e in fields.entries) {
      if (simple &&
          !['rule_key', 'item_category', 'base_points'].contains(e.key)) {
        continue;
      }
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
    if (simple) {
      data['rule_key'] =
          widget.rule?.ruleKey ??
          'smart_bin_${fields['item_category']!.text}_$_newRuleToken';
    }
    Navigator.pop(context, data);
  }

  void changeStatus() {
    if (!widget.canEdit()) return;
    Navigator.pop(context, <String, dynamic>{
      '_action': 'state',
      '_discard_changes': fields.entries.any(
        (e) => e.value.text.trim() != initialFields[e.key]!.trim(),
      ),
    });
  }

  String? validate(String key, String? value) {
    final text = value!.trim();
    if (key.endsWith('_at') || key.startsWith('effective_')) {
      if (text.isEmpty && key != 'effective_from') return null;
      return DateTime.tryParse(text) == null ||
              !RegExp(r'(Z|[+-]\d\d:\d\d)$').hasMatch(text)
          ? 'Enter an ISO date and time with time zone.'
          : null;
    }
    if (key == 'weight_points_per_kg') {
      final n = double.tryParse(text);
      return n == null || !n.isFinite || n < 0
          ? 'Enter a nonnegative rate.'
          : null;
    }
    if (key.endsWith('points')) {
      final n = int.tryParse(text);
      return n == null ||
              n < 0 ||
              n > 2147483647 ||
              (key == 'max_points' && n == 0)
          ? 'Enter a valid whole number of points.'
          : null;
    }
    if (text.isEmpty || text.length > 100) return 'Enter 1–100 characters.';
    if (key == 'item_category' &&
        !RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(text)) {
      return 'Use a lowercase category key.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    scrollable: true,
    title: Text(widget.rule == null ? 'New rule' : 'Edit rule'),
    content: SizedBox(
      width: 520,
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              simple
                  ? widget.rule == null
                        ? 'Set the points for one accepted item. Publish the rule when you are ready.'
                        : 'Update the points for this item. Previous awards stay unchanged.'
                  : 'Dates use ISO format with a time zone, e.g. 2026-12-01T00:00:00+08:00. Campaign dates must both be supplied when a bonus is set.',
            ),
            const SizedBox(height: 12),
            if (!simple || widget.rule == null)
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
                onChanged: widget.rule != null
                    ? null
                    : (s) => setState(() => source = s!),
              ),
            for (final e in fields.entries)
              if (!simple || ['item_category', 'base_points'].contains(e.key))
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: simple && e.key == 'item_category'
                      ? DropdownButtonFormField<String>(
                          initialValue:
                              smartBinRewardItems.containsKey(e.value.text)
                              ? e.value.text
                              : null,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Item type',
                          ),
                          items: [
                            for (final item in smartBinRewardItems.entries)
                              DropdownMenuItem(
                                value: item.key,
                                child: Text(item.value),
                              ),
                          ],
                          validator: (v) =>
                              v == null ? 'Choose an item type.' : null,
                          onChanged: widget.rule != null
                              ? null
                              : (v) => setState(() => e.value.text = v!),
                        )
                      : TextFormField(
                          controller: e.value,
                          readOnly: e.key == 'rule_key' && widget.rule != null,
                          keyboardType: e.key.endsWith('points')
                              ? TextInputType.number
                              : TextInputType.text,
                          decoration: InputDecoration(
                            labelText: switch (e.key) {
                              'rule_key' => 'Rule key',
                              'item_category' =>
                                'Category key (e.g. usb_cable)',
                              'base_points' =>
                                simple
                                    ? 'Points per accepted item'
                                    : 'Base points',
                              'weight_points_per_kg' =>
                                'Optional points per kg',
                              'max_points' => 'Maximum points per activity',
                              'campaign_bonus_points' =>
                                'Campaign bonus points',
                              'effective_from' => 'Effective from',
                              'effective_to' => 'Effective until (optional)',
                              'campaign_start_at' =>
                                'Campaign start (optional)',
                              _ => 'Campaign end (optional)',
                            },
                          ),
                          validator: (v) => validate(e.key, v),
                        ),
                ),
            if (widget.rule != null) ...[
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: context.colors.field,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: context.colors.lineSoft),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Rule status',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.colors.muted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.rule!.isActive ? 'Published' : 'Inactive',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: widget.rule!.isActive
                            ? context.colors.green
                            : context.colors.muted,
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: changeStatus,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: widget.rule!.isActive
                            ? context.colors.red
                            : context.colors.green,
                        side: BorderSide(
                          color:
                              (widget.rule!.isActive
                                      ? context.colors.red
                                      : context.colors.green)
                                  .withValues(alpha: .35),
                        ),
                      ),
                      icon: Icon(
                        widget.rule!.isActive
                            ? Icons.pause_circle_outline
                            : Icons.publish_outlined,
                        size: 20,
                      ),
                      label: Text(
                        widget.rule!.isActive
                            ? 'Deactivate rule'
                            : 'Publish rule',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    ),
    cancelAction: TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    actions: [
      FilledButton(
        onPressed: save,
        child: Text(widget.rule == null ? 'Save rule' : 'Save changes'),
      ),
    ],
  );
}
