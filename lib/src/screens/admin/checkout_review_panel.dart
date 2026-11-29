import 'package:flutter/material.dart';
import '../../services/marketplace_store.dart';
import '../../models/service_flow_data.dart';
import '../../widgets/app_widgets.dart';

class CheckoutReviewPanel extends StatefulWidget {
  const CheckoutReviewPanel({super.key, required this.store});
  final CheckoutReviewStore store;
  @override
  State<CheckoutReviewPanel> createState() => _CheckoutReviewPanelState();
}

class _CheckoutReviewPanelState extends State<CheckoutReviewPanel> {
  late Future<List<Map<String, dynamic>>> rows = widget.store.reviewQueue();
  String? busy, message, unresolved;
  final session = TextEditingController();
  @override
  void dispose() {
    session.dispose();
    super.dispose();
  }

  Future<void> verify(String id, {String? sessionId}) async {
    if (busy != null) return;
    setState(() {
      busy = id;
      message = null;
    });
    try {
      final state = await widget.store.checkPayment(id, sessionId: sessionId);
      if (!mounted) return;
      setState(() {
        message = switch (state) {
          'paid' => 'Payment confirmed. The order is available in All orders.',
          'expired' =>
            'Checkout closed. The stock and any reserved voucher were released.',
          'open' =>
            'Checkout recovered. The customer can resume or cancel payment.',
          'processing' =>
            'Stripe is processing the payment. The reservation is held.',
          'preparing' =>
            'Checkout is still being prepared. Check again shortly.',
          _ =>
            'No verified session found. Check the original Stripe account for the checkout reference.',
        };
        unresolved = state == 'needs_evidence' ? id : null;
        session.clear();
        rows = widget.store.reviewQueue();
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          message =
              'Verification was unsuccessful. Check the Stripe session ID and retry.';
          unresolved = id;
        });
      }
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (message != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            message!,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      FutureBuilder<List<Map<String, dynamic>>>(
        future: rows,
        builder: (context, s) {
          if (s.hasError) {
            return TextButton(
              onPressed: () =>
                  setState(() => rows = widget.store.reviewQueue()),
              child: const Text('Retry payment list'),
            );
          }
          if (!s.hasData) return const LinearProgressIndicator();
          if (s.data!.isEmpty) {
            return const SurfaceCard(
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.check_circle_outline),
                title: Text('No payments need verification.'),
                subtitle: Text(
                  'Interrupted Stripe checkouts will appear here.',
                ),
              ),
            );
          }
          return Column(
            children: [
              Text(
                'Payments to verify (${s.data!.length})',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Text(
                'Stock stays reserved while Stripe verifies the payment.',
              ),
              for (final row in s.data!)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SurfaceCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          formatRm((row['amount'] as num).toDouble()),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Checkout reference',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        SelectableText(row['checkout_id'] as String),
                        const SizedBox(height: 6),
                        Text(
                          formatMalaysiaDayTime(
                            DateTime.parse(
                              row['created_at'] as String,
                            ).toLocal(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (unresolved == row['checkout_id']) ...[
                          TextField(
                            controller: session,
                            enabled: busy == null,
                            decoration: const InputDecoration(
                              labelText:
                                  'Stripe Checkout Session ID (optional)',
                              hintText: 'cs_…',
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        FilledButton.icon(
                          onPressed: busy != null
                              ? null
                              : () => verify(
                                  row['checkout_id'] as String,
                                  sessionId:
                                      unresolved == row['checkout_id'] &&
                                          session.text.trim().isNotEmpty
                                      ? session.text.trim()
                                      : null,
                                ),
                          icon: const Icon(Icons.sync),
                          label: Text(
                            busy == row['checkout_id']
                                ? 'Checking…'
                                : 'Verify with Stripe',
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
