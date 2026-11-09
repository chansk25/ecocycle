import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/reward_voucher_data.dart';
import '../../services/reward_store.dart';
import '../../services/reward_voucher_store.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/app_notice.dart';
import '../../widgets/app_loading_indicator.dart';

class AdminRewardOffersPage extends StatefulWidget {
  const AdminRewardOffersPage({super.key});
  @override
  State<AdminRewardOffersPage> createState() => _AdminRewardOffersPageState();
}

class _AdminRewardOffersPageState extends State<AdminRewardOffersPage> {
  late final SupabaseRewardVoucherStore store;
  late final StreamSubscription<String?> auth;
  List<RewardOffer> rows = [];
  bool loading = false, more = false;
  String? error, owner;
  int epoch = 0;
  @override
  void initState() {
    super.initState();
    store = SupabaseRewardVoucherStore(Supabase.instance.client);
    owner = store.userId;
    auth = store.accountChanges.listen((id) {
      if (id == owner) return;
      owner = id;
      epoch++;
      setState(() {
        rows = [];
        more = false;
        loading = false;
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

  Future<void> load({bool next = false}) async {
    if (loading) return;
    final request = ++epoch;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final data = await store.offers(after: next ? rows.last.offerId : null);
      if (!mounted || request != epoch) return;
      setState(() {
        rows = next ? [...rows, ...data.rows] : data.rows;
        more = data.hasMore;
      });
    } catch (e) {
      if (mounted && request == epoch) {
        setState(() => error = rewardErrorMessage(e));
      }
    }
    if (mounted && request == epoch) setState(() => loading = false);
  }

  Future<void> create() async {
    final request = epoch;
    final data = await showEcoDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => const _OfferDialog(),
    );
    if (data == null || !mounted || request != epoch) return;
    setState(() => loading = true);
    try {
      await store.createOffer(data);
      if (mounted && request == epoch) {
        setState(() => loading = false);
        await load();
      }
    } catch (e) {
      if (mounted && request == epoch) {
        setState(() {
          loading = false;
          error = rewardErrorMessage(e);
        });
      }
    }
  }

  Future<void> publish(RewardOffer offer) async {
    final request = epoch;
    final yes = await showEcoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          offer.isActive
              ? 'Stop offering this voucher?'
              : 'Publish this voucher?',
        ),
        content: Text(
          '${offer.title}\n${offer.pointsCost} points · RM ${(offer.discountCents / 100).toStringAsFixed(2)} discount\nMinimum spend RM ${(offer.minimumSpendCents / 100).toStringAsFixed(2)} · ${offer.validityDays} days\nIssued vouchers keep their original terms.',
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
    if (yes != true || !mounted || request != epoch) return;
    setState(() => loading = true);
    try {
      await store.publishOffer(offer.offerId, !offer.isActive);
      if (mounted && request == epoch) {
        setState(() => loading = false);
        await load();
      }
    } catch (e) {
      if (mounted && request == epoch) {
        setState(() {
          loading = false;
          error = rewardErrorMessage(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Voucher catalogue')),
    body: AppPage(
      maxWidth: 800,
      children: [
        ScreenTitle(
          title: 'Voucher catalogue',
          subtitle: 'Published versions keep their original terms',
          trailing: IconButton(
            tooltip: 'Refresh offers',
            onPressed: loading ? null : load,
            icon: loading
                ? const AppLoadingIndicator()
                : const Icon(Icons.refresh),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: loading ? null : create,
          icon: const Icon(Icons.add),
          label: const Text('Create inactive offer'),
        ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (rows.isEmpty && !loading && error == null)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('No voucher offers configured.'),
          ),
        for (final o in rows)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${o.title} · v${o.version}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  Text(
                    '${o.pointsCost} points · Minimum RM ${(o.minimumSpendCents / 100).toStringAsFixed(2)} · ${o.validityDays} days',
                  ),
                  Text(
                    '${o.isActive ? 'Published' : 'Inactive'} · Redeemed ${o.redeemedCount}${o.stockLimit == null ? '' : ' / ${o.stockLimit}'}',
                  ),
                  Text(o.terms),
                  TextButton(
                    onPressed: loading ? null : () => publish(o),
                    child: Text(o.isActive ? 'Deactivate' : 'Publish'),
                  ),
                ],
              ),
            ),
          ),
        if (more)
          TextButton(
            onPressed: loading ? null : () => load(next: true),
            child: const Text('More offers'),
          ),
      ],
    ),
  );
}

class _OfferDialog extends StatefulWidget {
  const _OfferDialog();
  @override
  State<_OfferDialog> createState() => _OfferDialogState();
}

class _OfferDialogState extends State<_OfferDialog> {
  final form = GlobalKey<FormState>();
  final fields = {
    for (final e in {
      'offer_key': 'marketplace_rm5',
      'title': 'RM5 Marketplace voucher',
      'points_cost': '500',
      'discount_cents': '500',
      'minimum_spend_cents': '700',
      'validity_days': '30',
      'stock_limit': '',
      'terms':
          'One voucher per order. No cash change. Unpaid cancellations release the voucher. A verified full refund restores it only within its original validity. Points are not refunded.',
    }.entries)
      e.key: TextEditingController(text: e.value),
  };
  @override
  void dispose() {
    for (final f in fields.values) {
      f.dispose();
    }
    super.dispose();
  }

  void save() {
    if (!form.currentState!.validate()) return;
    final data = <String, dynamic>{};
    for (final e in fields.entries) {
      final text = e.value.text.trim();
      data[e.key] = ['offer_key', 'title', 'terms'].contains(e.key)
          ? text
          : text.isEmpty
          ? null
          : int.parse(text);
    }
    Navigator.pop(context, data);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    constraints: const BoxConstraints.tightFor(width: 560),
    title: const Text('Create inactive voucher offer'),
    content: SingleChildScrollView(
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Amounts below are in cents: 500 = RM5. Reference choices are RM5 for 500 points or RM10 for 950 points. Review all terms before publishing. Keep at least RM2 payable after discount.',
            ),
            for (final e in fields.entries)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: TextFormField(
                  controller: e.value,
                  decoration: InputDecoration(
                    labelText: switch (e.key) {
                      'offer_key' => 'Offer key',
                      'title' => 'Title',
                      'points_cost' => 'Points cost',
                      'discount_cents' => 'Discount (cents)',
                      'minimum_spend_cents' => 'Minimum order (cents)',
                      'validity_days' => 'Validity (days)',
                      'stock_limit' => 'Stock limit (blank = unlimited)',
                      _ => 'Terms',
                    },
                  ),
                  validator: (value) {
                    final text = value!.trim();
                    if (['offer_key', 'title', 'terms'].contains(e.key)) {
                      return text.isEmpty ? 'Enter a value.' : null;
                    }
                    if (text.isEmpty && e.key == 'stock_limit') return null;
                    final n = int.tryParse(text);
                    if (n == null || n < 0 || n > 2147483647) {
                      return 'Enter a valid whole number.';
                    }
                    if ([
                          'points_cost',
                          'discount_cents',
                          'validity_days',
                        ].contains(e.key) &&
                        n == 0) {
                      return 'Must be greater than zero.';
                    }
                    if (e.key == 'validity_days' && n > 365) {
                      return 'Maximum 365 days.';
                    }
                    if (e.key == 'minimum_spend_cents' &&
                        n <
                            (int.tryParse(fields['discount_cents']!.text) ??
                                    0) +
                                200) {
                      return 'Minimum order must leave RM2 payable.';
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
      FilledButton(onPressed: save, child: const Text('Save inactive offer')),
    ],
  );
}
