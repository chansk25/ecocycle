import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../models/reward_voucher_data.dart';
import '../../services/reward_store.dart';
import '../../services/reward_voucher_store.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/reward_publication_badge.dart';
import '../../widgets/app_notice.dart';
import '../../widgets/app_confirmation.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../theme/app_theme.dart';

class AdminRewardOffersPage extends StatefulWidget {
  const AdminRewardOffersPage({super.key, this.embedded = false, this.store});
  final bool embedded;
  final AdminRewardOfferStore? store;
  @override
  State<AdminRewardOffersPage> createState() => AdminRewardOffersPageState();
}

class AdminRewardOffersPageState extends State<AdminRewardOffersPage> {
  late final AdminRewardOfferStore store;
  late final StreamSubscription<String?> auth;
  List<RewardOffer> rows = [];
  bool loading = false, more = false, dialogOpen = false;
  bool get busy => loading || dialogOpen;
  String? error, owner;
  int epoch = 0;
  @override
  void initState() {
    super.initState();
    store =
        widget.store ?? SupabaseRewardVoucherStore(Supabase.instance.client);
    owner = store.userId;
    auth = store.accountChanges.listen((id) {
      if (id == owner) return;
      owner = id;
      epoch++;
      setState(() {
        rows = [];
        more = false;
        loading = false;
        dialogOpen = false;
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
    if (busy) return;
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

  String failureMessage(Object e) {
    if (e is PostgrestException) {
      if (e.code == '40001') {
        return 'This voucher changed. Refresh the page and try again.';
      }
      if (['22023', '23514', '23502', '22003'].contains(e.code)) {
        if (e.message.contains('offer key') ||
            e.message.contains('Stock limit')) {
          return e.message;
        }
        return 'Check the voucher details and try again.';
      }
    }
    return rewardErrorMessage(e);
  }

  Future<void> perform(String action, Future<void> Function() mutation) async {
    final requestOwner = owner;
    final request = epoch;
    setState(() {
      loading = true;
      error = null;
    });
    String? failure;
    try {
      await mutation();
    } catch (e) {
      failure = failureMessage(e);
    }
    if (!mounted || request != epoch || requestOwner != store.userId) return;
    setState(() {
      loading = false;
      error = failure;
    });
    final reload = failure == null || ['publish', 'activate'].contains(action);
    final expectedEpoch = reload ? epoch + 1 : epoch;
    if (reload) await load();
    if (!mounted || requestOwner != store.userId || epoch != expectedEpoch) {
      return;
    }
    final past = switch (action) {
      'create' => 'created',
      'edit' => 'updated',
      'delete' => 'deleted',
      'publish' => 'published',
      'activate' => 'activated',
      _ => 'deactivated',
    };
    final failureTitle = switch (action) {
      'create' => 'creation',
      'edit' => 'update',
      'delete' => 'deletion',
      'publish' => 'publishing',
      'activate' => 'activation',
      _ => 'deactivation',
    };
    await AppNotice.show(
      context,
      failure ?? 'Voucher $past.',
      title: failure == null
          ? 'Voucher $past successfully!'
          : 'Voucher $failureTitle unsuccessful',
      kind: failure == null ? NoticeKind.success : NoticeKind.error,
    );
  }

  Future<void> edit([RewardOffer? offer]) async {
    if (busy) return;
    final request = epoch;
    setState(() => dialogOpen = true);
    final data = await showEcoDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _OfferDialog(
        offer: offer,
        changes: store.accountChanges,
        canEdit: () => mounted && request == epoch && owner == store.userId,
      ),
    );
    if (!mounted) return;
    setState(() => dialogOpen = false);
    if (data == null || request != epoch || owner != store.userId) return;
    if (offer == null || offer.isActive) {
      final yes = await showEcoConfirmation(
        context: context,
        title: offer == null ? 'Publish voucher?' : 'Save voucher changes?',
        target: offer?.title ?? data['title'] as String,
        message: offer == null
            ? 'Make this voucher available for customers to redeem?'
            : 'Changes apply to future redemptions. Existing customer vouchers keep their original terms.',
        confirmLabel: offer == null ? 'Confirm publishing' : 'Confirm changes',
        canConfirm: () =>
            mounted && request == epoch && owner == store.userId && !busy,
      );
      if (yes != true ||
          !mounted ||
          request != epoch ||
          owner != store.userId) {
        return;
      }
    }
    await perform(
      offer == null ? 'publish' : 'edit',
      () => offer == null
          ? store.createOffer(data)
          : store.editOffer(offer, data),
    );
  }

  Future<void> changeActivation(RewardOffer offer) async {
    if (busy) return;
    final request = epoch;
    final yes = await showEcoConfirmation(
      context: context,
      title: offer.isActive ? 'Deactivate voucher?' : 'Activate voucher?',
      target: offer.title,
      subtitle:
          '${offer.pointsCost} points · RM ${(offer.discountCents / 100).toStringAsFixed(2)} discount',
      message: offer.isActive
          ? 'Stop new redemptions? Existing customer vouchers stay valid.'
          : 'Make this voucher available for customers to redeem?',
      confirmLabel: offer.isActive
          ? 'Confirm deactivation'
          : 'Confirm activation',
      destructive: offer.isActive,
      canConfirm: () =>
          mounted && request == epoch && owner == store.userId && !busy,
    );
    if (yes != true || !mounted || request != epoch || owner != store.userId) {
      return;
    }
    await perform(
      offer.isActive ? 'deactivate' : 'activate',
      () => store.publishOffer(offer, !offer.isActive),
    );
  }

  Future<void> delete(RewardOffer offer) async {
    if (busy) return;
    final request = epoch;
    final yes = await showEcoConfirmation(
      context: context,
      title: 'Delete voucher?',
      target: offer.title,
      subtitle:
          '${offer.pointsCost} points · RM ${(offer.discountCents / 100).toStringAsFixed(2)} discount',
      message:
          'Remove this voucher from the catalogue? Existing customer vouchers and redemption history stay unchanged.',
      confirmLabel: 'Confirm delete',
      destructive: true,
      canConfirm: () =>
          mounted && request == epoch && owner == store.userId && !busy,
    );
    if (yes != true || !mounted || request != epoch || owner != store.userId) {
      return;
    }
    await perform('delete', () => store.deleteOffer(offer));
  }

  Widget offerActions(RewardOffer offer) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: 'Edit voucher',
        onPressed: busy ? null : () => edit(offer),
        icon: const Icon(Icons.edit_outlined, size: 22),
        color: context.colors.ink,
      ),
      PopupMenuButton<String>(
        tooltip: 'More voucher actions',
        enabled: !busy,
        icon: Icon(Icons.more_vert, color: context.colors.ink, size: 24),
        onSelected: (action) =>
            action == 'state' ? changeActivation(offer) : delete(offer),
        itemBuilder: (_) => [
          PopupMenuItem(
            value: 'state',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  offer.isActive
                      ? Icons.pause_circle_outline
                      : Icons.play_circle_outline,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    offer.isActive ? 'Deactivate voucher' : 'Activate voucher',
                  ),
                ),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'delete',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.delete_outline, color: context.colors.red, size: 20),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    'Delete voucher',
                    style: TextStyle(color: context.colors.red),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ],
  );

  Widget _header(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final createButton = FilledButton.icon(
        style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
        onPressed: busy ? null : () => edit(),
        icon: const Icon(Icons.add, size: 19),
        label: const Text('Create voucher'),
      );
      final titleRow = Row(
        children: [
          const Expanded(
            child: Text(
              'Voucher catalogue',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
          ),
          if (constraints.maxWidth >= 560) ...[
            createButton,
            if (!widget.embedded) const SizedBox(width: 8),
          ],
          if (!widget.embedded)
            IconButton(
              tooltip: 'Refresh offers',
              onPressed: busy ? null : load,
              icon: loading
                  ? const AppLoadingIndicator(size: 20)
                  : const Icon(Icons.refresh),
            ),
        ],
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          titleRow,
          if (constraints.maxWidth < 560) ...[
            const SizedBox(height: 10),
            Align(alignment: Alignment.centerLeft, child: createButton),
          ],
        ],
      );
    },
  );

  List<Widget> _content(BuildContext context) => [
    _header(context),
    if (error != null)
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(error!, style: TextStyle(color: context.colors.red)),
      ),
    if (rows.isEmpty && !loading && error == null)
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: Text('No vouchers configured yet.'),
      ),
    for (final offer in rows)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: SurfaceCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final title = Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.local_offer_outlined,
                        color: context.colors.green,
                        size: 23,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          offer.title,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  );
                  final summary = Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      title,
                      const SizedBox(height: 8),
                      Text(
                        '${offer.pointsCost} points · RM ${(offer.discountCents / 100).toStringAsFixed(2)} discount',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: context.colors.green,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Minimum order RM ${(offer.minimumSpendCents / 100).toStringAsFixed(2)} · Valid for ${offer.validityDays} days',
                        style: TextStyle(
                          fontSize: 13,
                          color: context.colors.muted,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Redeemed ${offer.redeemedCount}${offer.stockLimit == null ? ' · Unlimited stock' : ' of ${offer.stockLimit}'}',
                        style: TextStyle(
                          fontSize: 13,
                          color: context.colors.muted,
                        ),
                      ),
                    ],
                  );
                  final status = RewardPublicationBadge(
                    active: offer.isActive,
                    activeLabel: 'Active',
                  );
                  if (constraints.maxWidth < 820 ||
                      MediaQuery.textScalerOf(context).scale(1) > 1.2) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            status,
                            const Spacer(),
                            offerActions(offer),
                          ],
                        ),
                        const SizedBox(height: 12),
                        summary,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: summary),
                      const SizedBox(width: 24),
                      SizedBox(
                        width: 124,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            offerActions(offer),
                            const SizedBox(height: 10),
                            status,
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),
              Material(
                type: MaterialType.transparency,
                child: ExpansionTile(
                  title: Text(
                    'Terms',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: context.colors.ink,
                    ),
                  ),
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(offer.terms),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    if (more)
      OutlinedButton(
        style: ecoActionOutline(context),
        onPressed: loading ? null : () => load(next: true),
        child: const Text('More vouchers'),
      ),
  ];

  @override
  Widget build(BuildContext context) => widget.embedded
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _content(context),
        )
      : Scaffold(
          appBar: AppBar(title: const Text('Voucher catalogue')),
          body: AppPage(maxWidth: 800, children: _content(context)),
        );
}

class _OfferDialog extends StatefulWidget {
  const _OfferDialog({
    this.offer,
    required this.canEdit,
    required this.changes,
  });
  final RewardOffer? offer;
  final bool Function() canEdit;
  final Stream<String?> changes;
  @override
  State<_OfferDialog> createState() => _OfferDialogState();
}

class _OfferDialogState extends State<_OfferDialog> {
  final form = GlobalKey<FormState>();
  late final Map<String, TextEditingController> fields;
  late final String offerKey;
  late final Map<String, FocusNode> focus;
  static const examples = {
    'title': 'e.g. RM5 voucher',
    'points_cost': 'e.g. 500',
    'discount_cents': 'e.g. 500',
    'minimum_spend_cents': 'e.g. 700',
    'validity_days': 'e.g. 30',
    'stock_limit': 'e.g. 10',
    'terms': 'e.g. One voucher per order.',
  };
  StreamSubscription<String?>? auth;
  @override
  void initState() {
    super.initState();
    offerKey = widget.offer?.offerKey ?? 'voucher_${const Uuid().v4()}';
    fields = {
      for (final e in {
        'title': widget.offer?.title ?? '',
        'points_cost': widget.offer?.pointsCost.toString() ?? '',
        'discount_cents': widget.offer?.discountCents.toString() ?? '',
        'minimum_spend_cents': widget.offer?.minimumSpendCents.toString() ?? '',
        'validity_days': widget.offer?.validityDays.toString() ?? '',
        'stock_limit': widget.offer?.stockLimit?.toString() ?? '',
        'terms': widget.offer?.terms ?? '',
      }.entries)
        e.key: TextEditingController(text: e.value),
    };
    focus = {
      for (final key in fields.keys)
        key: FocusNode()
          ..addListener(() {
            if (mounted) setState(() {});
          }),
    };
    auth = widget.changes.listen((_) {
      if (mounted && !widget.canEdit()) Navigator.of(context).pop();
    });
  }

  @override
  void dispose() {
    auth?.cancel();
    for (final f in fields.values) {
      f.dispose();
    }
    for (final node in focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  void save() {
    if (!widget.canEdit() || !form.currentState!.validate()) return;
    final data = <String, dynamic>{'offer_key': offerKey};
    for (final e in fields.entries) {
      final text = e.value.text.trim();
      data[e.key] = ['title', 'terms'].contains(e.key)
          ? text
          : text.isEmpty
          ? null
          : int.parse(text);
    }
    Navigator.pop(context, data);
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    scrollable: true,
    title: Text(widget.offer == null ? 'Create voucher' : 'Edit voucher'),
    content: SizedBox(
      width: 520,
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.offer != null) ...[
              const Text(
                'Changes apply to future redemptions. Existing vouchers stay unchanged.',
              ),
              const SizedBox(height: 8),
            ],
            for (final e in fields.entries)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: TextFormField(
                  key: ValueKey('voucher-field-${e.key}'),
                  controller: e.value,
                  focusNode: focus[e.key],
                  minLines: e.key == 'terms' ? 2 : 1,
                  maxLines: e.key == 'terms' ? 4 : 1,
                  keyboardType: ['title', 'terms'].contains(e.key)
                      ? TextInputType.text
                      : TextInputType.number,
                  decoration: InputDecoration(
                    floatingLabelBehavior: FloatingLabelBehavior.always,
                    helperText: e.key == 'stock_limit'
                        ? 'Blank = unlimited'
                        : null,
                    hintText: widget.offer == null && !focus[e.key]!.hasFocus
                        ? examples[e.key]
                        : null,
                    labelText: switch (e.key) {
                      'title' => 'Title',
                      'points_cost' => 'Points cost',
                      'discount_cents' => 'Discount (cents)',
                      'minimum_spend_cents' => 'Minimum order (cents)',
                      'validity_days' => 'Validity (days)',
                      'stock_limit' => 'Stock limit',
                      _ => 'Terms',
                    },
                  ),
                  validator: (value) {
                    final text = value!.trim();
                    if (['title', 'terms'].contains(e.key)) {
                      final limit = e.key == 'title' ? 120 : 1000;
                      return text.isEmpty || text.length > limit
                          ? 'Enter 1–$limit characters.'
                          : null;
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
                    if (e.key == 'stock_limit' &&
                        n < (widget.offer?.redeemedCount ?? 0)) {
                      return 'Cannot be below ${widget.offer!.redeemedCount} redeemed vouchers.';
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
            if (widget.offer != null) ...[
              const SizedBox(height: 20),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: widget.offer!.isActive
                      ? context.colors.greenSoft.withValues(alpha: .35)
                      : context.colors.field,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: context.colors.lineSoft),
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 16,
                  runSpacing: 12,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: widget.offer!.isActive
                                ? context.colors.greenSoft
                                : context.colors.panel,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            Icons.local_offer_outlined,
                            size: 21,
                            color: widget.offer!.isActive
                                ? context.colors.green
                                : context.colors.muted,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Voucher status',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: context.colors.ink,
                          ),
                        ),
                      ],
                    ),
                    RewardPublicationBadge(
                      active: widget.offer!.isActive,
                      activeLabel: 'Active',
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
        child: Text(widget.offer == null ? 'Publish' : 'Save changes'),
      ),
    ],
  );
}
