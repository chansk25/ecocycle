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
import '../../widgets/admin_tier_benefits_section.dart';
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
  final tierBenefitsKey = GlobalKey<AdminTierBenefitsSectionState>();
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
          existingItems: {
            for (final r in rules)
              if (r.sourceType == 'smart_bin_disposal' && r.deletedAt == null)
                normalizeRewardItemType(r.itemCategory),
          },
          accountChanges: store.accountChanges,
          canEdit: () => requestOwner != null && store.userId == requestOwner,
        ),
      );
    } finally {
      _ruleDialogOpen = false;
    }
    if (data == null || !mounted || store.userId != requestOwner) return;
    if (rule == null || rule.isActive) {
      final confirmed = await showEcoConfirmation(
        context: context,
        title: rule == null ? 'Create rule?' : 'Save rule changes?',
        target: rule?.sourceType == 'marketplace_order'
            ? 'Marketplace purchases'
            : rewardRuleItemLabel(data['item_category'] as String),
        subtitle: rule?.sourceType == 'marketplace_order'
            ? '${data['base_points']} points per RM10 spent'
            : '${data['base_points']} points per accepted item',
        message: rule == null
            ? 'Save this rule as Inactive? Activate it when the bin supports the item.'
            : 'Use the updated rule for future rewards? Previously awarded points stay unchanged.',
        confirmLabel: rule == null ? 'Create rule' : 'Confirm changes',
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
      if (rule == null) {
        await store.createSmartBinRule(
          itemType: data['item_category'] as String,
          points: data['base_points'] as int,
          requestId: data['_request_id'] as String,
        );
      } else {
        await store.saveRule(data, existing: rule);
      }
    } catch (e) {
      failure = rewardErrorMessage(e);
    }
    if (!mounted || store.userId != requestOwner) return;
    setState(() {
      loading = false;
      error = failure;
    });
    if (failure == null || rule == null) await load();
    if (!mounted || store.userId != requestOwner) return;
    await AppNotice.show(
      context,
      failure ??
          (rule == null
              ? 'Reward rule created as Inactive.'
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

  Future<void> changeActivation(RewardRule rule) async {
    if (loading || _ruleDialogOpen) return;
    final requestOwner = store.userId;
    final confirmed = await showEcoConfirmation(
      context: context,
      title: rule.isActive ? 'Deactivate this rule?' : 'Activate this rule?',
      target: rewardRuleItemLabel(rule.itemCategory),
      message: (rule.isActive
          ? 'Stop using this rule for future rewards? Previously awarded points stay unchanged.'
          : rule.sourceType == 'smart_bin_disposal'
          ? 'Activate this rule for accepted items? The item must be supported by the Smart Bin.'
          : rule.sourceType == 'marketplace_order'
          ? 'Activate earning for future Marketplace purchases? Pending orders keep their original rate.'
          : 'Activate this rule using its configured dates and rates?'),
      confirmLabel: rule.isActive
          ? 'Confirm deactivation'
          : 'Confirm activation',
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
              : 'Reward rule activated.'),
      title: failure == null
          ? (rule.isActive
                ? 'Rule deactivated successfully!'
                : 'Rule activated successfully!')
          : (rule.isActive
                ? 'Rule deactivation unsuccessful'
                : 'Rule activation unsuccessful'),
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
                    tierBenefitsKey.currentState?.load();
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
      Divider(height: 1, color: context.colors.line),
      const SizedBox(height: 24),
      AdminTierBenefitsSection(key: tierBenefitsKey, store: store),
      const SizedBox(height: 24),
      Divider(height: 1, color: context.colors.line),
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
              const SizedBox(height: 12),
              OutlinedButton(
                style: ecoActionOutline(context),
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
      Divider(height: 1, color: context.colors.line),
      const SizedBox(height: 24),
      const Text(
        'Reward rules',
        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 5),
      Text(
        'Set points for accepted items and Marketplace purchases.',
        style: TextStyle(fontSize: 13, color: context.colors.muted),
      ),
      if (rules.any((r) => r.sourceType == 'marketplace_order')) ...[
        const SizedBox(height: 24),
        _ruleGroupHeader(
          'Marketplace',
          'Points for purchases after discounts.',
        ),
        ..._ruleCards('marketplace_order'),
        const SizedBox(height: 28),
        Divider(height: 1, color: context.colors.lineSoft),
      ],
      const SizedBox(height: 24),
      Row(
        children: [
          Expanded(
            child: _ruleGroupHeader(
              'Smart Bin',
              'Points for each accepted item.',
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
      const SizedBox(height: 2),
      if (!rules.any((r) => r.sourceType == 'smart_bin_disposal') &&
          !moreRules &&
          !loading &&
          error == null)
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'No Smart Bin rules yet. Create a rule to set the points for each item type.',
          ),
        ),
      ..._ruleCards('smart_bin_disposal'),
      if (rules.any((r) => r.sourceType == 'home_collection')) ...[
        const SizedBox(height: 28),
        Divider(height: 1, color: context.colors.lineSoft),
        const SizedBox(height: 24),
        _ruleGroupHeader(
          'Home Collection',
          'Points for eligible collection activities.',
        ),
        ..._ruleCards('home_collection'),
      ],
      if (moreRules)
        OutlinedButton(
          style: ecoActionOutline(context),
          onPressed: loading ? null : () => load(nextRules: true),
          child: const Text('More rules'),
        ),
    ],
  );

  Widget _ruleGroupHeader(String title, String subtitle) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 5),
      Text(
        subtitle,
        style: TextStyle(fontSize: 13, color: context.colors.muted),
      ),
    ],
  );

  List<Widget> _ruleCards(String source) => [
    for (final rule in rules.where((r) => r.sourceType == source))
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: AdminRewardRuleCard(
          key: ValueKey('reward-rule-${rule.ruleId}'),
          rule: rule,
          onEdit: loading ? null : () => edit(rule),
          onToggle: loading ? null : () => changeActivation(rule),
          onDelete: loading || source == 'marketplace_order'
              ? null
              : () => delete(rule),
        ),
      ),
  ];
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
  Widget build(BuildContext context) => EcoDialog(
    constraints: const BoxConstraints.tightFor(width: 560),
    title: const Text('Wallet history'),
    content: SizedBox(
      width: 512,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(error!),
              ),
            if (rows.isEmpty && !loading && error == null)
              const Text('No reward transactions yet.'),
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: RewardTransactionCard(
                  transaction: row,
                  store: widget.store,
                  showAdminDetails: true,
                ),
              ),
            if (loading) const AppLoadingIndicator(),
            if (!changedAccount && (more || error != null))
              OutlinedButton(
                style: ecoActionOutline(context),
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
    required this.existingItems,
    required this.accountChanges,
    required this.canEdit,
  });
  final RewardRule? rule;
  final Set<String> existingItems;
  final Stream<String?> accountChanges;
  final bool Function() canEdit;
  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  final form = GlobalKey<FormState>();
  final _newRuleToken = const Uuid().v4();
  late final Map<String, TextEditingController> fields;
  late final String source;
  late final StreamSubscription<String?> identity;
  bool get marketplace => source == 'marketplace_order';
  bool get simple => source == 'smart_bin_disposal' || marketplace;
  @override
  void initState() {
    super.initState();
    final r = widget.rule;
    source = r?.sourceType ?? 'smart_bin_disposal';
    String date(DateTime? value) => value?.toUtc().toIso8601String() ?? '';
    fields = {
      for (final e in <String, String>{
        'rule_key': r?.ruleKey ?? '',
        'item_category': r == null
            ? ''
            : r.sourceType == 'smart_bin_disposal'
            ? rewardRuleItemLabel(r.itemCategory)
            : r.itemCategory,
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
      data['item_category'] =
          widget.rule?.itemCategory ??
          normalizeRewardItemType(fields['item_category']!.text);
      if (widget.rule == null) {
        data.remove('rule_key');
        data['_request_id'] = _newRuleToken;
      } else {
        data['rule_key'] = widget.rule!.ruleKey;
      }
    }
    if (marketplace) {
      data.addAll({
        'weight_points_per_kg': 0,
        'max_points': 2147483647,
        'campaign_bonus_points': 0,
        'campaign_start_at': null,
        'campaign_end_at': null,
        'effective_from': widget.rule!.effectiveFrom.toUtc().toIso8601String(),
        'effective_to': null,
      });
    }
    Navigator.pop(context, data);
  }

  String? validate(String key, String? value) {
    final text = value!.trim();
    if (simple && key == 'item_category') {
      final normalized = normalizeRewardItemType(text);
      if (!RegExp(r'^[a-z][a-z0-9_]{0,99}$').hasMatch(normalized)) {
        return 'Enter an item type using letters, numbers and spaces.';
      }
      if (widget.rule == null && widget.existingItems.contains(normalized)) {
        return 'This item already has a rule. Edit the existing rule.';
      }
      return null;
    }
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
              marketplace
                  ? 'Set the points earned for each RM10 of products after discounts. Changes apply to future purchases. Pending orders keep their original rate.'
                  : simple
                  ? widget.rule == null
                        ? 'New rules start inactive. Activate them when the bin supports the item.'
                        : 'Update the points for this item. Previous awards stay unchanged.'
                  : 'Dates use ISO format with a time zone, e.g. 2026-12-01T00:00:00+08:00. Campaign dates must both be supplied when a bonus is set.',
            ),
            const SizedBox(height: 12),
            if (!simple)
              ecoSelectField<String>(
                context,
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
                onChanged: null,
              ),
            for (final e in fields.entries)
              if ((!simple ||
                      ['item_category', 'base_points'].contains(e.key)) &&
                  !(marketplace && e.key == 'item_category'))
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: TextFormField(
                    controller: e.value,
                    readOnly:
                        widget.rule != null &&
                        (e.key == 'rule_key' ||
                            (simple && e.key == 'item_category')),
                    keyboardType: e.key.endsWith('points')
                        ? TextInputType.number
                        : TextInputType.text,
                    decoration: InputDecoration(
                      hintText:
                          simple &&
                              e.key == 'item_category' &&
                              widget.rule == null
                          ? 'e.g. Phone charger'
                          : null,
                      labelText: switch (e.key) {
                        'rule_key' => 'Rule key',
                        'item_category' =>
                          simple
                              ? 'Item type'
                              : 'Category key (e.g. usb_cable)',
                        'base_points' =>
                          marketplace
                              ? 'Points per RM10 spent'
                              : simple
                              ? 'Points per accepted item'
                              : 'Base points',
                        'weight_points_per_kg' => 'Optional points per kg',
                        'max_points' => 'Maximum points per activity',
                        'campaign_bonus_points' => 'Campaign bonus points',
                        'effective_from' => 'Effective from',
                        'effective_to' => 'Effective until (optional)',
                        'campaign_start_at' => 'Campaign start (optional)',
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
                      widget.rule!.isActive ? 'Active' : 'Inactive',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: widget.rule!.isActive
                            ? context.colors.green
                            : context.colors.muted,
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
        child: Text(widget.rule == null ? 'Create rule' : 'Save changes'),
      ),
    ],
  );
}
