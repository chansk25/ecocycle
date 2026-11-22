import 'dart:async';
import 'package:flutter/material.dart';
import '../models/reward_tier_benefits.dart';
import '../services/reward_store.dart';
import '../theme/app_theme.dart';
import 'app_notice.dart';
import 'app_confirmation.dart';
import 'app_loading_indicator.dart';
import 'reward_tier_benefits.dart';

class AdminTierBenefitsSection extends StatefulWidget {
  const AdminTierBenefitsSection({super.key, required this.store});
  final RewardStore store;
  @override
  State<AdminTierBenefitsSection> createState() =>
      AdminTierBenefitsSectionState();
}

class AdminTierBenefitsSectionState extends State<AdminTierBenefitsSection> {
  AdminRewardTierBenefits? policy;
  late final StreamSubscription<String?> auth;
  String? owner, error;
  int epoch = 0;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    owner = widget.store.userId;
    auth = widget.store.accountChanges.listen((id) {
      if (id == owner) return;
      epoch++;
      owner = id;
      setState(() {
        policy = null;
        error = null;
        busy = false;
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

  Future<void> load() async {
    if (busy || owner == null) return;
    final request = ++epoch;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.store.adminTierBenefits();
      if (!mounted || request != epoch) return;
      setState(() => policy = result);
    } catch (_) {
      if (mounted && request == epoch) {
        setState(() => error = 'Level benefits could not be loaded.');
      }
    } finally {
      if (mounted && request == epoch) setState(() => busy = false);
    }
  }

  Future<void> edit() async {
    if (busy || policy == null) return;
    final original = policy!, requestOwner = owner;
    final result = await showEcoDialog<(int, int)>(
      context: context,
      builder: (_) => _BenefitsDialog(
        policy: original,
        store: widget.store,
        owner: requestOwner,
      ),
    );
    if (result == null || !mounted || owner != requestOwner) return;
    final confirmed = await showEcoConfirmation(
      context: context,
      title: 'Save level benefits?',
      target: 'Silver ${result.$1}% · Gold ${result.$2}%',
      message:
          'Use these point discounts for future voucher redemptions? Existing vouchers stay unchanged.',
      confirmLabel: 'Confirm changes',
      canConfirm: () => mounted && owner == requestOwner && !busy,
    );
    if (confirmed != true || !mounted || owner != requestOwner) return;
    setState(() => busy = true);
    String? failure;
    try {
      await widget.store.saveTierBenefits(
        silverPercent: result.$1,
        goldPercent: result.$2,
        expectedRevision: original.revision,
      );
    } catch (e) {
      failure = rewardErrorMessage(e);
    }
    if (!mounted || owner != requestOwner) return;
    setState(() => busy = false);
    await load();
    if (!mounted || owner != requestOwner) return;
    await AppNotice.show(
      context,
      failure ?? 'Level benefits updated.',
      title: failure == null
          ? 'Benefits updated successfully!'
          : 'Benefits update unsuccessful',
      kind: failure == null ? NoticeKind.success : NoticeKind.error,
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          const Expanded(
            child: Text(
              'Level benefits',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
          ),
          IconButton(
            tooltip: 'Edit level benefits',
            onPressed: busy || policy == null || error != null ? null : edit,
            icon: const Icon(Icons.edit_outlined),
          ),
        ],
      ),
      Text(
        'Set voucher point discounts for Silver and Gold.',
        style: TextStyle(fontSize: 13, color: context.colors.muted),
      ),
      const SizedBox(height: 12),
      if (busy && policy == null) const Center(child: AppLoadingIndicator()),
      if (error != null) ...[
        Text(error!),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: busy ? null : load,
            child: const Text('Retry benefits'),
          ),
        ),
      ],
      if (policy != null) RewardTierBenefitCards(benefits: policy!),
    ],
  );
}

class _BenefitsDialog extends StatefulWidget {
  const _BenefitsDialog({
    required this.policy,
    required this.store,
    required this.owner,
  });
  final AdminRewardTierBenefits policy;
  final RewardStore store;
  final String? owner;
  @override
  State<_BenefitsDialog> createState() => _BenefitsDialogState();
}

class _BenefitsDialogState extends State<_BenefitsDialog> {
  final form = GlobalKey<FormState>();
  late final TextEditingController silver, gold;
  late final StreamSubscription<String?> auth;
  @override
  void initState() {
    super.initState();
    silver = TextEditingController(
      text: widget.policy.silverPercent.toString(),
    );
    gold = TextEditingController(text: widget.policy.goldPercent.toString());
    auth = widget.store.accountChanges.listen((id) {
      if (mounted && id != widget.owner) Navigator.of(context).pop();
    });
  }

  @override
  void dispose() {
    auth.cancel();
    silver.dispose();
    gold.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    scrollable: true,
    title: const Text('Edit level benefits'),
    content: SizedBox(
      width: 520,
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Customers use fewer points when redeeming vouchers. Basic uses the standard point cost.',
            ),
            const SizedBox(height: 16),
            for (final pair in [('Silver', silver), ('Gold', gold)])
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: TextFormField(
                  controller: pair.$2,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: '${pair.$1} points discount (%)',
                    helperText: pair.$1 == 'Gold'
                        ? 'At least Silver; maximum 50%.'
                        : '0–50%.',
                  ),
                  validator: (value) {
                    final n = int.tryParse(value!.trim());
                    if (n == null || n < 0 || n > 50) {
                      return 'Enter a whole percentage from 0 to 50.';
                    }
                    if (pair.$1 == 'Gold' &&
                        n < (int.tryParse(silver.text.trim()) ?? 0)) {
                      return 'Gold must be at least Silver.';
                    }
                    return null;
                  },
                ),
              ),
          ],
        ),
      ),
    ),
    cancelAction: TextButton(
      onPressed: () => Navigator.of(context).pop(),
      child: const Text('Cancel'),
    ),
    actions: [
      FilledButton(
        onPressed: () {
          if (widget.store.userId != widget.owner ||
              !form.currentState!.validate()) {
            return;
          }
          Navigator.of(
            context,
          ).pop((int.parse(silver.text.trim()), int.parse(gold.text.trim())));
        },
        child: const Text('Save changes'),
      ),
    ],
  );
}
