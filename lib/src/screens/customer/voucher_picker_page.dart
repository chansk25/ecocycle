import 'dart:async';
import 'package:flutter/material.dart';
import '../../models/reward_voucher_data.dart';
import '../../models/service_flow_data.dart' show formatDay, malaysiaClock;
import '../../services/reward_voucher_store.dart';
import '../../services/reward_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_widgets.dart';

class VoucherPickerPage extends StatefulWidget {
  const VoucherPickerPage({
    super.key,
    required this.store,
    required this.subtotalCents,
    this.selectedId,
  });
  final RewardVoucherStore store;
  final int subtotalCents;
  final String? selectedId;
  @override
  State<VoucherPickerPage> createState() => _VoucherPickerPageState();
}

class _VoucherPickerPageState extends State<VoucherPickerPage> {
  late final StreamSubscription<String?> auth;
  bool changedAccount = false;
  List<RewardVoucher> rows = [];
  bool loading = false, more = false;
  String? error;
  @override
  void initState() {
    super.initState();
    final owner = widget.store.userId;
    auth = widget.store.accountChanges.listen((id) {
      if (id != owner && mounted) {
        setState(() {
          changedAccount = true;
          rows = [];
          loading = false;
          more = false;
          error = 'Your account changed. Close this window.';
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

  Future<void> load({bool restart = false}) async {
    if (loading || changedAccount) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final page = await widget.store.vouchers(
        after: restart || rows.isEmpty ? null : rows.last.redemptionId,
      );
      if (!mounted || changedAccount) return;
      setState(() {
        rows = [if (!restart) ...rows, ...page.rows];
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
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Choose a voucher')),
    body: AppPage(
      onRefresh: () => load(restart: true),
      children: [
        AmountRow(
          label: 'Order subtotal',
          value: 'RM ${(widget.subtotalCents / 100).toStringAsFixed(2)}',
          emphasized: true,
        ),
        const SizedBox(height: 6),
        Text(
          'Choose one voucher for this purchase.',
          style: TextStyle(color: context.colors.muted),
        ),
        const SizedBox(height: 18),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(error!),
          ),
        if (rows.isEmpty && !loading && error == null)
          const Text(
            'No vouchers yet. Redeem one from your Reward Wallet first.',
          ),
        for (final v in [
          ...rows.where(
            (v) => v.checkoutRestriction(widget.subtotalCents) == null,
          ),
          ...rows.where(
            (v) => v.checkoutRestriction(widget.subtotalCents) != null,
          ),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.confirmation_number_outlined,
                        color: context.accent,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'RM ${(v.offer.discountCents / 100).toStringAsFixed(2)} off',
                          style: AppType.heading(
                            size: 21,
                            weight: FontWeight.w800,
                            color: context.accentDeep,
                            height: 1.25,
                          ),
                        ),
                      ),
                      if (widget.selectedId == v.redemptionId)
                        const Icon(
                          Icons.check_circle_outline,
                          semanticLabel: 'Selected',
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    v.offer.title,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Minimum order RM ${(v.offer.minimumSpendCents / 100).toStringAsFixed(2)}',
                  ),
                  Text(
                    'Expires ${formatDay(malaysiaClock(v.expiresAt))}',
                    style: TextStyle(color: context.colors.muted),
                  ),
                  if (v.offer.terms.isNotEmpty)
                    PlainExpansion(
                      child: ExpansionTile(
                        key: PageStorageKey(v.redemptionId),
                        title: const Text(
                          'Voucher terms',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        expandedAlignment: Alignment.centerLeft,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(v.offer.terms),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 8),
                  if (v.checkoutRestriction(widget.subtotalCents)
                      case final reason?)
                    Text(
                      reason,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    )
                  else
                    FilledButton.tonalIcon(
                      onPressed: () => Navigator.pop(context, v),
                      icon: const Icon(Icons.local_offer_outlined),
                      label: const Text('Use voucher'),
                    ),
                ],
              ),
            ),
          ),
        if (loading) const Center(child: AppLoadingIndicator()),
        if (more || error != null)
          OutlinedButton(
            style: ecoActionOutline(context),
            onPressed: loading || changedAccount ? null : load,
            child: Text(error != null ? 'Retry' : 'More vouchers'),
          ),
      ],
    ),
  );
}
