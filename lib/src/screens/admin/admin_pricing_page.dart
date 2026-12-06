import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/admin_data.dart';
import '../../models/service_flow_data.dart';
import '../../services/admin_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import 'admin_widgets.dart';

/// Appraisal pricing: condition factors and the trade-in reference catalog
/// the estimate is built from (Project 1 Figure 4.41).
class AdminPricingPage extends StatefulWidget {
  const AdminPricingPage({super.key, this.store});

  final AdminStore? store;

  @override
  State<AdminPricingPage> createState() => _AdminPricingPageState();
}

class _AdminPricingPageState extends State<AdminPricingPage> {
  late final AdminStore _store =
      widget.store ?? SupabaseAdminStore(Supabase.instance.client);
  final _search = TextEditingController();
  Future<List<PricingRule>>? _rules;
  Future<List<PriceReference>>? _catalog;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reload() => setState(() {
    _rules = _store.loadPricingRules();
    _catalog = _store.searchCatalog(_search.text);
  });

  void _runSearch() => setState(() {
    _catalog = _store.searchCatalog(_search.text);
  });

  void _message(String text) => AppNotice.show(context, text);

  Future<void> _editFactor(PricingRule rule) async {
    final factor = await showEcoDialog<double>(
      context: context,
      builder: (_) => _FactorDialog(rule: rule),
    );
    if (factor == null || !mounted) return;
    try {
      await _store.setConditionFactor(rule, factor);
      if (!mounted) return;
      _message(
        '${rule.question}: ${rule.answer} saved. New estimates use it now.',
      );
      // A block body: an arrow would return the Future to setState, which
      // debug builds reject with an assertion.
      setState(() {
        _rules = _store.loadPricingRules();
      });
    } catch (error) {
      if (mounted) _message(adminErrorMessage(error));
    }
  }

  Future<void> _editReference(PriceReference reference) async {
    final result = await showEcoDialog<(double, bool)>(
      context: context,
      builder: (_) => _ReferenceDialog(reference: reference),
    );
    if (result == null || !mounted) return;
    try {
      await _store.updatePriceReference(reference.id, result.$1, result.$2);
      if (!mounted) return;
      _message('${reference.name} saved.');
      _runSearch();
    } catch (error) {
      if (mounted) _message(adminErrorMessage(error));
    }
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
              title: 'AI Pricing',
              subtitle: 'Condition factors and trade-in reference catalog',
              owner: 'Pricing rules',
            ),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _reload,
            icon: Icon(AppIcons.refresh, color: context.colors.green),
          ),
        ],
      ),
      const SizedBox(height: 18),
      SurfaceCard(
        color: context.colors.blueSoft,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(AppIcons.calculator, color: context.colors.blueDeep),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                'Estimate = reference price × every condition factor. A factor '
                'of 0.85 takes 15% off. Changes apply to new estimates at once; '
                'saved estimates keep the factors they were made with.',
                style: TextStyle(color: context.colors.blueDeep, height: 1.35),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      LayoutBuilder(
        builder: (context, constraints) {
          final rules = _rulesCard();
          final catalog = _catalogCard();
          if (constraints.maxWidth < 900) {
            return Column(
              children: [rules, const SizedBox(height: 18), catalog],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 5, child: rules),
              const SizedBox(width: 16),
              Expanded(flex: 6, child: catalog),
            ],
          );
        },
      ),
    ],
  );

  Widget _rulesCard() => SurfaceCard(
    padding: EdgeInsets.zero,
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AdminCardTitle(
            'Condition factors',
            subtitle: 'Tap an answer to change how much it reduces the price.',
          ),
          Divider(height: 1, color: context.colors.line),
          FutureBuilder<List<PricingRule>>(
            future: _rules,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return AdminPanelMessage(adminErrorMessage(snapshot.error!));
              }
              if (!snapshot.hasData) return const AdminLoading();
              final groups = <String, List<PricingRule>>{};
              for (final rule in snapshot.data!) {
                groups.putIfAbsent(rule.conditionKey, () => []).add(rule);
              }
              if (groups.isEmpty) {
                return const AdminPanelMessage('No pricing rules found.');
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _FactorColumns(),
                  Divider(height: 1, color: context.colors.line),
                  for (final group in groups.values) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 14, 18, 2),
                      child: Text(
                        group.first.question.toUpperCase(),
                        style: TextStyle(
                          color: context.colors.muted,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    for (final rule in group)
                      ListTile(
                        key: ValueKey('rule-${rule.key}'),
                        dense: true,
                        title: Text(rule.answer),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: _factorWidth,
                              child: Text(
                                rule.factor.toStringAsFixed(3),
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: _effectWidth,
                              child: Text(
                                _factorEffect(rule.factor),
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  color: rule.factor >= 0.999
                                      ? context.colors.muted
                                      : context.colors.red,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              AppIcons.edit,
                              size: 17,
                              color: context.colors.muted,
                            ),
                          ],
                        ),
                        onTap: () => _editFactor(rule),
                      ),
                  ],
                  const SizedBox(height: 8),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );

  Widget _catalogCard() => SurfaceCard(
    padding: EdgeInsets.zero,
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AdminCardTitle(
            'Reference catalog',
            subtitle:
                'Trade-in reference prices. Turn a model off to stop new '
                'estimates for it.',
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('catalog-search'),
                    controller: _search,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _runSearch(),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(AppIcons.search),
                      hintText: 'Brand, model or capacity',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  key: const Key('catalog-search-button'),
                  // The theme's full-width buttons cannot sit in a Row.
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(96, 54),
                  ),
                  onPressed: _runSearch,
                  child: const Text('Search'),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: context.colors.line),
          FutureBuilder<List<PriceReference>>(
            future: _catalog,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return AdminPanelMessage(adminErrorMessage(snapshot.error!));
              }
              if (!snapshot.hasData) return const AdminLoading();
              final items = snapshot.data!;
              if (items.isEmpty) {
                return const AdminPanelMessage('No models match.');
              }
              return Column(
                children: [
                  for (final item in items)
                    ListTile(
                      key: ValueKey('reference-${item.id}'),
                      leading: SoftIcon(
                        icon: item.category == 'Tablet'
                            ? AppIcons.tablet
                            : AppIcons.mobile,
                        color: item.active
                            ? AppColors.green
                            : context.colors.muted,
                        size: 38,
                      ),
                      title: Text(
                        item.name,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(
                        '${item.category}'
                        '${item.sourceMonth == null ? '' : ' · source ${_month(item.sourceMonth!)}'}',
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            formatRm(item.tradeInReference),
                            style: const TextStyle(fontWeight: FontWeight.w900),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            item.active ? 'Offered' : 'Not offered',
                            style: TextStyle(
                              fontSize: 12,
                              color: item.active
                                  ? context.colors.green
                                  : context.colors.red,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      onTap: () => _editReference(item),
                    ),
                  if (items.length >= 60)
                    const AdminPanelMessage(
                      'Showing the first 60 models. Search to narrow the list.',
                    ),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );
}

const _factorWidth = 64.0;
const _effectWidth = 88.0;

/// Names the three columns of the condition factor list.
class _FactorColumns extends StatelessWidget {
  const _FactorColumns();

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      color: context.colors.ink,
      fontSize: 12,
      fontWeight: FontWeight.w800,
    );
    return ListTile(
      key: const Key('factor-columns'),
      dense: true,
      title: Text('Answer', style: style),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: _factorWidth,
            child: Tooltip(
              message: 'Estimate = reference price × factor',
              child: Text('Factor', textAlign: TextAlign.right, style: style),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: _effectWidth,
            child: Tooltip(
              message: 'How much this answer takes off the price',
              child: Text(
                'Price effect',
                textAlign: TextAlign.right,
                style: style,
              ),
            ),
          ),
          // Keeps the labels above their values: the rows end with an icon.
          const SizedBox(width: 21),
        ],
      ),
    );
  }
}

String _factorEffect(double factor) {
  if (factor >= 0.999) return 'no change';
  return '−${((1 - factor) * 100).round()}%';
}

String _month(DateTime date) => formatDay(date).split(' ').skip(1).join(' ');

class _FactorDialog extends StatefulWidget {
  const _FactorDialog({required this.rule});

  final PricingRule rule;

  @override
  State<_FactorDialog> createState() => _FactorDialogState();
}

class _FactorDialogState extends State<_FactorDialog> {
  late final _controller = TextEditingController(
    text: widget.rule.factor.toStringAsFixed(3),
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final value = double.tryParse(_controller.text.trim());
    if (value == null || value < 0.01 || value > 1) {
      setState(() => _error = 'Enter a factor between 0.01 and 1.00.');
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    cancelAction: TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    title: Text('${widget.rule.question}: ${widget.rule.answer}'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const Key('factor-field'),
          controller: _controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Factor (0.01 to 1.00)',
            errorText: _error,
          ),
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 16),
        Text(
          '1.00 keeps the full price. 0.80 takes 20% off.',
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
      ],
    ),
    actions: [
      FilledButton(
        key: const Key('save-factor'),
        onPressed: _save,
        child: const Text('Save factor'),
      ),
    ],
  );
}

class _ReferenceDialog extends StatefulWidget {
  const _ReferenceDialog({required this.reference});

  final PriceReference reference;

  @override
  State<_ReferenceDialog> createState() => _ReferenceDialogState();
}

class _ReferenceDialogState extends State<_ReferenceDialog> {
  late final _controller = TextEditingController(
    text: widget.reference.tradeInReference.toStringAsFixed(2),
  );
  late bool _active = widget.reference.active;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final value = double.tryParse(_controller.text.trim().replaceAll(',', ''));
    if (value == null || value < 0 || value > 99999) {
      setState(() => _error = 'Enter a price between RM 0 and RM 99,999.');
      return;
    }
    Navigator.pop(context, (value, _active));
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    cancelAction: TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    title: Text(widget.reference.name),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          key: const Key('reference-price-field'),
          controller: _controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Trade-in reference (RM)',
            prefixText: 'RM ',
            errorText: _error,
          ),
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 16),
        SwitchListTile.adaptive(
          key: const Key('reference-active'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Offer estimates for this model'),
          value: _active,
          onChanged: (value) => setState(() => _active = value),
        ),
      ],
    ),
    actions: [
      FilledButton(
        key: const Key('save-reference'),
        onPressed: _save,
        child: const Text('Save'),
      ),
    ],
  );
}
