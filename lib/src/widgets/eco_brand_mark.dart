import 'package:flutter/material.dart';

/// The supplied mint monogram includes its own light/dark-safe background.
class EcoBrandMark extends StatelessWidget {
  const EcoBrandMark({super.key, this.size = 44});
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * .28),
    child: Image.asset(
      'assets/brand/ecocycle-mint.jpg',
      width: size,
      height: size,
      fit: BoxFit.cover,
      cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
      excludeFromSemantics: true,
    ),
  );
}
