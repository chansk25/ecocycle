import 'package:flutter/material.dart';

/// Shared customer loading style. Parent button constraints can make it compact.
class AppLoadingIndicator extends StatelessWidget {
  const AppLoadingIndicator({
    super.key,
    this.size = 28,
    this.strokeWidth = 2,
    this.color,
    this.semanticsLabel = 'Loading',
  });

  final double size, strokeWidth;
  final Color? color;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: CircularProgressIndicator(
      strokeWidth: strokeWidth,
      color: color,
      semanticsLabel: semanticsLabel,
    ),
  );
}
