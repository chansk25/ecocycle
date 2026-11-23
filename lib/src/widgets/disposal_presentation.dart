import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'app_loading_indicator.dart';
import 'app_widgets.dart';

/// Shared presentation for the real disposal page and its labelled demo.
class DisposalPageHeader extends StatelessWidget {
  const DisposalPageHeader({
    super.key,
    required this.loading,
    this.onRefresh,
    this.reloadTooltip = 'Reload disposal data',
    this.title = 'Disposal QR',
    this.subtitle = 'Choose a bin, then show your code to its scanner.',
  });
  final bool loading;
  final VoidCallback? onRefresh;
  final String reloadTooltip;
  final String title, subtitle;

  @override
  Widget build(BuildContext context) => ScreenTitle(
    title: title,
    subtitle: subtitle,
    trailing: IconButton(
      tooltip: reloadTooltip,
      onPressed: loading ? null : onRefresh,
      icon: loading
          ? const AppLoadingIndicator(
              size: 22,
              semanticsLabel: 'Loading disposal data',
            )
          : const Icon(Icons.refresh),
    ),
  );
}

class DisposalProgress extends StatelessWidget {
  const DisposalProgress({super.key, required this.current});
  final int current;

  @override
  Widget build(BuildContext context) {
    final onBlue = Theme.of(context).brightness == Brightness.dark
        ? context.colors.bg
        : Colors.white;
    return Row(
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
                        child: AnimatedContainer(
                          duration: AppMotion.of(context, AppMotion.fast),
                          width: 32,
                          height: 32,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: index <= current
                                ? context.colors.blue
                                : context.colors.lineSoft,
                          ),
                          child: index < current
                              ? Icon(Icons.check, size: 16, color: onBlue)
                              : Text(
                                  '${index + 1}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: index == current
                                        ? onBlue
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
                          ? context.colors.blueDeep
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
            color: warning ? context.colors.amberSoft : context.colors.blueSoft,
          ),
          child: Icon(
            icon,
            size: 27,
            color: warning ? context.colors.amber : context.colors.blueDeep,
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
