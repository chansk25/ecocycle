import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'app_loading_indicator.dart';

/// Shared presentation for the real disposal page and its labelled demo.
class DisposalPageHeader extends StatelessWidget {
  const DisposalPageHeader({
    super.key,
    required this.loading,
    this.onRefresh,
    this.reloadTooltip = 'Reload disposal data',
  });
  final bool loading;
  final VoidCallback? onRefresh;
  final String reloadTooltip;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(20, 20, 12, 20),
    decoration: BoxDecoration(
      gradient: AppGradients.brand,
      borderRadius: BorderRadius.circular(AppRadii.lg),
    ),
    child: Row(
      children: [
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Disposal QR',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 27,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.7,
                ),
              ),
              SizedBox(height: 5),
              Text(
                'A small drop. A better tomorrow.',
                style: TextStyle(color: Colors.white, fontSize: 12),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: reloadTooltip,
          onPressed: loading ? null : onRefresh,
          icon: loading
              ? const AppLoadingIndicator(
                  size: 22,
                  color: Colors.white,
                  semanticsLabel: 'Loading disposal data',
                )
              : const Icon(Icons.refresh, color: Colors.white),
        ),
      ],
    ),
  );
}

class DisposalProgress extends StatelessWidget {
  const DisposalProgress({super.key, required this.current});
  final int current;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (var index = 0; index < 3; index++)
        Expanded(
          child: Semantics(
            key: ValueKey('disposal-step-$index'),
            label: 'Step ${index + 1} of 3',
            selected: index == current,
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Divider(
                        height: 1,
                        color: index == 0
                            ? Colors.transparent
                            : context.colors.line,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Container(
                        width: 27,
                        height: 27,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: index <= current
                              ? context.colors.green
                              : context.colors.lineSoft,
                        ),
                        child: index < current
                            ? Icon(
                                Icons.check,
                                size: 16,
                                color: Theme.of(context).colorScheme.onPrimary,
                              )
                            : Text(
                                '${index + 1}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: index == current
                                      ? Theme.of(context).colorScheme.onPrimary
                                      : context.colors.muted,
                                ),
                              ),
                      ),
                    ),
                    Expanded(
                      child: Divider(
                        height: 1,
                        color: index == 2
                            ? Colors.transparent
                            : context.colors.line,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  ['Choose bin', 'Show QR', 'Deposit'][index],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: index == current
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: index == current
                        ? context.colors.greenDeep
                        : context.colors.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

class DisposalGuidance extends StatelessWidget {
  const DisposalGuidance({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    required this.warning,
  });
  final IconData icon;
  final String title, message;
  final bool warning;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
    child: Column(
      children: [
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: warning
                ? context.colors.amberSoft
                : context.colors.greenSoft,
          ),
          child: Icon(
            icon,
            size: 27,
            color: warning ? context.colors.amber : context.colors.greenDeep,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 7),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
      ],
    ),
  );
}
