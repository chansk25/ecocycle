import 'package:flutter/material.dart';
import '../../widgets/staff_interactions.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/buyback_payment.dart';
import '../../models/service_flow_data.dart';
import '../../services/buyback_payment_store.dart';
import '../../services/error_messages.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../shared/buyback_payment_page.dart';
import 'admin_widgets.dart';

class BuybackPayoutsPage extends StatefulWidget {
  const BuybackPayoutsPage({super.key, this.store, this.transfersOnly = false});
  final bool transfersOnly;
  final BuybackPaymentStore? store;
  @override
  State<BuybackPayoutsPage> createState() => _BuybackPayoutsPageState();
}

class _BuybackPayoutsPageState extends State<BuybackPayoutsPage> {
  late final store =
      widget.store ?? SupabaseBuybackPaymentStore(Supabase.instance.client);
  late Future<List<BuybackPayment>> rows = store.load();
  late String filter = widget.transfersOnly ? 'transfers' : 'pending';
  String query = '';
  void refresh() => setState(() {
    rows = store.load();
  });

  /// Whether [p] is listed under [filter] with the current search text.
  bool _listed(BuybackPayment p, String filter) =>
      "${p.text('customer_name')} ${p.text('device_name')} ${bookingRef(p.bookingId)}"
          .toLowerCase()
          .contains(query) &&
      switch (filter) {
        'all' => true,
        'transfers' => p.status == 'pending' && !p.cash,
        'issues' => p.issueOpen,
        _ => p.status == filter,
      };

  @override
  Widget build(BuildContext context) => AppPage(
    maxWidth: 1240,
    padding: const EdgeInsets.fromLTRB(26, 25, 26, 36),
    children: [
      Row(
        children: [
          const Expanded(
            child: AdminHeader(
              title: 'Buyback payouts',
              subtitle: 'Customer payments for collected devices',
              owner: 'Payments',
            ),
          ),
          IconButton(
            tooltip: 'Refresh payouts',
            onPressed: refresh,
            icon: Icon(Icons.refresh, color: context.colors.green),
          ),
        ],
      ),
      const SizedBox(height: 20),
      TextField(
        onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search),
          hintText: 'Search customer, device or booking',
        ),
      ),
      const SizedBox(height: 16),
      FutureBuilder<List<BuybackPayment>>(
        future: rows,
        builder: (context, snapshot) => Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final f in [
              ('pending', 'To pay'),
              ('transfers', 'Transfers to pay'),
              ('paid', 'Recorded'),
              ('issues', 'Payment issues'),
              ('all', 'All'),
            ])
              ChoiceChip(
                label: FilterCountLabel(
                  f.$2,
                  snapshot.connectionState == ConnectionState.done
                      ? snapshot.data?.where((p) => _listed(p, f.$1)).length
                      : null,
                  selected: filter == f.$1,
                ),
                selected: filter == f.$1,
                onSelected: (_) => setState(() => filter = f.$1),
              ),
          ],
        ),
      ),
      const SizedBox(height: 20),
      FutureBuilder<List<BuybackPayment>>(
        future: rows,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Text(friendlyErrorMessage(snapshot.error!));
          }
          final all = snapshot.data!;
          final matching = all.where((p) => _listed(p, 'all'));
          final visible = all.where((p) => _listed(p, filter)).toList();
          final cashPending = matching
              .where((p) => p.cash && p.status == 'pending')
              .length;
          final otherCash = cashPending == 0
              ? ''
              : ' · $cashPending pending cash (see All)';
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(switch (filter) {
                'transfers' => '${visible.length} awaiting transfer$otherCash',
                'pending' => '${visible.length} awaiting payment',
                'issues' => '${visible.length} open payment issues',
                'paid' => '${visible.length} recorded payments',
                _ => '${visible.length} payouts',
              }, style: TextStyle(color: context.colors.muted)),
              const SizedBox(height: 16),
              if (visible.isEmpty)
                const SurfaceCard(child: Text('No payouts in this view.')),
              for (final p in visible)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: SurfaceCard(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final details = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.text('device_name'),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${p.text('customer_name')} · ${bookingRef(p.bookingId)}',
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  p.amountLabel,
                                  style: TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.bold,
                                    color: context.colors.green,
                                  ),
                                ),
                                StatusBadge(
                                  p.statusLabel,
                                  color: p.paid
                                      ? context.colors.green
                                      : context.colors.amber,
                                ),
                                if (p.issueOpen)
                                  StatusBadge(
                                    'Payment issue',
                                    color: context.colors.amber,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Text(p.methodLabel),
                          ],
                        );
                        final action = _action(p);
                        // A phone keeps the button under the details.
                        if (box.maxWidth < 560) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              details,
                              const SizedBox(height: 12),
                              action,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: details),
                            const SizedBox(width: 16),
                            action,
                          ],
                        );
                      },
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ],
  );

  /// Opens the payment. Only a transfer still to be made is the main action.
  Widget _action(BuybackPayment p) {
    Future<void> open() async {
      await Navigator.push(
        context,
        StaffAppearance.route<void>(
          context,
          builder: (_) => BuybackPaymentPage(
            bookingId: p.bookingId,
            admin: true,
            store: store,
          ),
        ),
      );
      if (mounted) refresh();
    }

    const icon = Icon(Icons.receipt_long_outlined);
    const compact = Size(0, 44);
    return p.status == 'pending' && !p.cash
        ? FilledButton.icon(
            onPressed: open,
            style: FilledButton.styleFrom(minimumSize: compact),
            icon: icon,
            label: const Text('Review & record transfer'),
          )
        : OutlinedButton.icon(
            onPressed: open,
            style: OutlinedButton.styleFrom(minimumSize: compact),
            icon: icon,
            label: const Text('View payment details'),
          );
  }
}
