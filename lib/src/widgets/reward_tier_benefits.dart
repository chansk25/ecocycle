import 'package:flutter/material.dart';
import '../models/reward_tier_benefits.dart';
import '../services/reward_store.dart';
import '../theme/app_theme.dart';
import 'app_loading_indicator.dart';
import 'app_widgets.dart' show ecoActionOutline;

class RewardTierBenefitCards extends StatelessWidget {
  const RewardTierBenefitCards({super.key, required this.benefits});
  final RewardTierBenefits benefits;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      Widget card(String tier) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: context.colors.field,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: context.colors.lineSoft),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.workspace_premium_outlined,
                  color: context.accent,
                  size: 21,
                ),
                const SizedBox(width: 8),
                Text(
                  '${tier[0].toUpperCase()}${tier.substring(1)}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              tier == 'basic'
                  ? 'Standard point cost'
                  : '${benefits.percentFor(tier)}% fewer points',
              style: TextStyle(
                color: context.accent,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '300 → ${benefits.exampleCost(tier)} points',
              style: TextStyle(color: context.colors.muted, fontSize: 12),
            ),
          ],
        ),
      );
      if (constraints.maxWidth >= 480) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final tier in ['basic', 'silver', 'gold']) ...[
              if (tier != 'basic') const SizedBox(width: 12),
              Expanded(child: card(tier)),
            ],
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final tier in ['basic', 'silver', 'gold']) ...[
            if (tier != 'basic') const SizedBox(height: 10),
            card(tier),
          ],
        ],
      );
    },
  );
}

class RewardTierBenefitsDetails extends StatefulWidget {
  const RewardTierBenefitsDetails({super.key, required this.store});
  final RewardStore store;
  @override
  State<RewardTierBenefitsDetails> createState() =>
      _RewardTierBenefitsDetailsState();
}

class _RewardTierBenefitsDetailsState extends State<RewardTierBenefitsDetails> {
  late Future<RewardTierBenefits> request;
  @override
  void initState() {
    super.initState();
    request = widget.store.tierBenefits();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<RewardTierBenefits>(
    future: request,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: AppLoadingIndicator());
      }
      if (snapshot.hasError || !snapshot.hasData) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Level benefits could not be loaded.'),
            const SizedBox(height: 12),
            OutlinedButton(
              style: ecoActionOutline(context),
              onPressed: () =>
                  setState(() => request = widget.store.tierBenefits()),
              child: const Text('Retry benefits'),
            ),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Level benefits',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          const Text('Use fewer points for the same voucher value.'),
          const SizedBox(height: 12),
          RewardTierBenefitCards(benefits: snapshot.data!),
          const SizedBox(height: 8),
          Text(
            'Example: a 300-point voucher. Costs round up to whole points.',
            style: TextStyle(fontSize: 12, color: context.colors.muted),
          ),
        ],
      );
    },
  );
}
