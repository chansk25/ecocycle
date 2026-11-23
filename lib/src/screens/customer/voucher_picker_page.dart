import 'dart:async';
import 'package:flutter/material.dart';
import '../../models/reward_voucher_data.dart';
import '../../models/service_flow_data.dart' show formatDay;
import '../../services/reward_voucher_store.dart';
import '../../services/reward_store.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_widgets.dart';

class VoucherPickerPage extends StatefulWidget {
  const VoucherPickerPage({
    super.key,
    required this.store,
    required this.subtotalCents,
  });
  final RewardVoucherStore store;
  final int subtotalCents;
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
        if (error != null) Text(error!),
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
                  Text(
                    v.offer.title,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  Text(
                    'Minimum order RM ${(v.offer.minimumSpendCents / 100).toStringAsFixed(2)}',
                  ),
                  Text(v.offer.terms),
                  Text('Expires ${formatDay(v.expiresAt.toLocal())}'),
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
                    TextButton.icon(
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
          TextButton(
            onPressed: loading ? null : load,
            child: Text(error != null ? 'Retry' : 'More vouchers'),
          ),
      ],
    ),
  );
}
