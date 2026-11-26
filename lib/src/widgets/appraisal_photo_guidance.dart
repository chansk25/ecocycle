import 'package:flutter/material.dart';

import '../theme/app_icons.dart';
import '../theme/app_theme.dart';

/// Read-only screen examples using the questionnaire's condition labels.
///
/// Embed in a scrolling page, or as the content of a scrollable EcoDialog.
/// The host owns scrolling; this guide does not select an answer or assess a photo.
class ScreenConditionGuide extends StatelessWidget {
  const ScreenConditionGuide({super.key, this.initiallyExpanded = false});

  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) => _ConditionGuide(
    initiallyExpanded: initiallyExpanded,
    body: false,
    title: 'Screen condition examples',
    examples: const [
      (
        _Condition.flawless,
        'Flawless',
        'No visible scratches, chips or cracks on the screen glass.',
      ),
      (
        _Condition.lightScratches,
        'Light scratches',
        'A few faint surface marks. The glass has no cracks.',
      ),
      (
        _Condition.heavyScratches,
        'Heavy scratches',
        'Many obvious scratches or deep scuffs across the glass, without cracks.',
      ),
      (
        _Condition.cracked,
        'Cracked',
        'A split, branching crack or chipped glass, rather than a surface scratch.',
      ),
      (
        _Condition.notWorking,
        'Not working',
        'The display or touch does not work properly. A dark screen alone does '
            'not prove a fault; a picture cannot confirm touch response.',
      ),
    ],
  );
}

/// Read-only back and frame examples; does not change questionnaire answers.
///
/// Embed in a scrolling page, or as the content of a scrollable EcoDialog.
class BodyConditionGuide extends StatelessWidget {
  const BodyConditionGuide({super.key, this.initiallyExpanded = false});

  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) => _ConditionGuide(
    initiallyExpanded: initiallyExpanded,
    body: true,
    title: 'Body condition examples',
    examples: const [
      (
        _Condition.flawless,
        'Flawless',
        'No visible scratches, dents or cracks on the back and frame.',
      ),
      (
        _Condition.lightScratches,
        'Light scratches',
        'A few faint marks on the back or frame, with no dents or cracks.',
      ),
      (
        _Condition.heavyScratches,
        'Heavy scratches',
        'Many visible scratches or worn patches on the back or frame.',
      ),
      (
        _Condition.dented,
        'Dented',
        'An indentation or misshapen corner or frame, beyond surface marks.',
      ),
      (
        _Condition.cracked,
        'Cracked',
        'A split or broken area in the back or casing.',
      ),
    ],
  );
}

/// Expandable capture advice only; camera/gallery actions belong to the host.
///
/// Defaults to collapsed. Place in a parent scroll view so expanded guidance
/// remains reachable on small screens and with enlarged text.
class AppraisalPhotoGuide extends StatelessWidget {
  const AppraisalPhotoGuide({super.key, this.initiallyExpanded = false});

  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) => _GuideDisclosure(
    title: 'Photo guidance',
    subtitle: 'Front of device · camera or gallery',
    initiallyExpanded: initiallyExpanded,
    children: const [
      _PhoneIllustration(
        condition: _Condition.flawless,
        body: false,
        framed: true,
        label: 'Front of a phone with all four corners inside the photo frame.',
      ),
      SizedBox(height: 16),
      _GuidanceStep(
        icon: AppIcons.mobile,
        title: 'Show the whole front',
        description:
            'Include the entire screen and all four corners. Leave '
            'space around every edge, with no fingers covering the phone.',
      ),
      _GuidanceStep(
        icon: AppIcons.image,
        title: 'Avoid glare and blur',
        description:
            'If safe, turn the screen off to hide patterned wallpaper. '
            'Use soft, even light. Avoid flash and direct glare. '
            'Move the camera slightly if a reflection hides the screen, '
            'and hold it steady so marks stay visible. '
            'A photo cannot confirm intact glass or display function.',
      ),
      _GuidanceStep(
        icon: AppIcons.camera,
        title: 'Use camera or gallery',
        description:
            'Take a photo with the camera or choose one from your '
            'gallery. If you are using the device being appraised, photograph '
            'it with another device and upload that photo from your gallery.',
      ),
      _SafeHandlingNote(photo: true),
    ],
  );
}

class _GuideDisclosure extends StatelessWidget {
  const _GuideDisclosure({
    required this.title,
    required this.subtitle,
    required this.initiallyExpanded,
    required this.children,
  });

  final String title;
  final String subtitle;
  final bool initiallyExpanded;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.md),
      side: BorderSide(color: colors.lineSoft),
    );
    return ExpansionTile(
      initiallyExpanded: initiallyExpanded,
      shape: shape,
      collapsedShape: shape,
      backgroundColor: colors.field,
      collapsedBackgroundColor: colors.field,
      textColor: colors.ink,
      collapsedTextColor: colors.ink,
      iconColor: colors.green,
      collapsedIconColor: colors.muted,
      tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      expansionAnimationStyle: AnimationStyle(
        duration: AppMotion.of(context, AppMotion.medium),
        curve: AppMotion.curve,
      ),
      title: Text(
        title,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(color: colors.muted, fontSize: 12, height: 1.4),
      ),
      children: children,
    );
  }
}

enum _Condition {
  flawless,
  lightScratches,
  heavyScratches,
  cracked,
  notWorking,
  dented,
}

class _ConditionGuide extends StatelessWidget {
  const _ConditionGuide({
    required this.body,
    required this.title,
    required this.examples,
    required this.initiallyExpanded,
  });

  final bool body;
  final String title;
  final List<(_Condition, String, String)> examples;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) => _GuideDisclosure(
    title: title,
    subtitle: 'Illustrations of visible condition',
    initiallyExpanded: initiallyExpanded,
    children: [
      Text(
        'Examples only; marks vary by phone. Compare the descriptions with your device.',
        style: TextStyle(color: context.colors.muted, height: 1.4),
      ),
      for (final (condition, label, description) in examples) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: context.colors.panel,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: context.colors.lineSoft),
          ),
          child: _ConditionExample(
            condition: condition,
            body: body,
            label: label,
            description: description,
          ),
        ),
      ],
      const SizedBox(height: 12),
      const _SafeHandlingNote(),
    ],
  );
}

class _ConditionExample extends StatelessWidget {
  const _ConditionExample({
    required this.condition,
    required this.body,
    required this.label,
    required this.description,
  });

  final _Condition condition;
  final bool body;
  final String label;
  final String description;

  @override
  Widget build(BuildContext context) {
    final illustration = _PhoneIllustration(
      condition: condition,
      body: body,
      label: '${body ? 'Back and frame' : 'Screen'}: $label. $description',
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: context.colors.ink,
            fontWeight: FontWeight.w800,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          description,
          style: TextStyle(color: context.colors.muted, height: 1.4),
        ),
      ],
    );
    // Give large text the full card width without imposing a fixed card height.
    // Avoid LayoutBuilder so the guide also supports AlertDialog intrinsic sizing.
    if (MediaQuery.textScalerOf(context).scale(14) > 20 ||
        MediaQuery.sizeOf(context).width <= 360) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [illustration, const SizedBox(height: 12), text],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 88, child: illustration),
        const SizedBox(width: 12),
        Expanded(child: text),
      ],
    );
  }
}

class _GuidanceStep extends StatelessWidget {
  const _GuidanceStep({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Icon(icon, size: 22, color: context.colors.green),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: context.colors.ink,
                  fontWeight: FontWeight.w800,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                description,
                style: TextStyle(color: context.colors.muted, height: 1.4),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _SafeHandlingNote extends StatelessWidget {
  const _SafeHandlingNote({this.photo = false});

  final bool photo;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: context.colors.blueSoft,
      borderRadius: BorderRadius.circular(AppRadii.sm),
    ),
    child: Text(
      'Never remove damaged glass or a damaged screen protector. '
      'Do not power on, charge or handle the phone if unsafe.'
      '${photo ? ' The screen can stay off. Skip the photo if it cannot be taken safely.' : ' Compare only what you can safely see or already know.'}',
      style: TextStyle(color: context.colors.blue, height: 1.4),
    ),
  );
}

class _PhoneIllustration extends StatelessWidget {
  const _PhoneIllustration({
    required this.condition,
    required this.body,
    required this.label,
    this.framed = false,
  });

  final _Condition condition;
  final bool body;
  final String label;
  final bool framed;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: 'Illustration only. $label',
    excludeSemantics: true,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: framed ? 144 : 88,
          height: framed ? 180 : 110,
          child: CustomPaint(
            painter: _PhonePainter(
              condition: condition,
              body: body,
              framed: framed,
              colors: context.colors,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Illustration only',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: context.colors.muted,
            fontSize: 12,
            height: 1.3,
          ),
        ),
      ],
    ),
  );
}

/// Geometry uses a 128 x 160 canvas; text stays in widgets for text scaling.
class _PhonePainter extends CustomPainter {
  const _PhonePainter({
    required this.condition,
    required this.body,
    required this.framed,
    required this.colors,
  });

  final _Condition condition;
  final bool body;
  final bool framed;
  final AppPalette colors;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    final scale = (size.width / 128).clamp(0.0, size.height / 160);
    canvas.translate(
      (size.width - 128 * scale) / 2,
      (size.height - 160 * scale) / 2,
    );
    canvas.scale(scale);

    final outline = Paint()
      ..color = colors.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final phone = Path()
      ..moveTo(42, 12)
      ..lineTo(86, 12)
      ..quadraticBezierTo(98, 12, 98, 24)
      ..lineTo(98, 136)
      ..quadraticBezierTo(98, 148, 86, 148)
      ..lineTo(42, 148)
      ..quadraticBezierTo(30, 148, 30, 136);
    if (condition == _Condition.dented) {
      phone
        ..lineTo(30, 105)
        ..quadraticBezierTo(44, 92, 32, 80)
        ..lineTo(30, 68);
    }
    phone
      ..lineTo(30, 24)
      ..quadraticBezierTo(30, 12, 42, 12)
      ..close();
    canvas.drawPath(phone, Paint()..color = colors.panel);
    canvas.drawPath(phone, outline);

    final face = RRect.fromRectAndRadius(
      const Rect.fromLTWH(36, 20, 56, 120),
      const Radius.circular(7),
    );
    canvas.drawRRect(
      face,
      Paint()..color = body ? colors.greenSoft : colors.blueSoft,
    );
    if (body) {
      final camera = RRect.fromRectAndRadius(
        const Rect.fromLTWH(41, 26, 24, 33),
        const Radius.circular(6),
      );
      canvas.drawRRect(camera, Paint()..color = colors.panel);
      canvas.drawCircle(const Offset(49, 35), 4, outline);
      canvas.drawCircle(const Offset(57, 49), 4, outline);
    } else {
      canvas.drawLine(const Offset(55, 25), const Offset(73, 25), outline);
      canvas.drawLine(const Offset(55, 134), const Offset(73, 134), outline);
    }

    canvas.save();
    canvas.clipRRect(face);
    final damage = Paint()
      ..color = colors.amber
      ..strokeWidth = 1.7
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    switch (condition) {
      case _Condition.flawless:
        break;
      case _Condition.lightScratches:
        canvas.drawLine(const Offset(51, 89), const Offset(66, 73), damage);
        canvas.drawLine(const Offset(61, 99), const Offset(71, 88), damage);
      case _Condition.heavyScratches:
        damage.strokeWidth = 2.5;
        for (var i = 0; i < 6; i++) {
          final y = 63.0 + i * 10;
          canvas.drawLine(Offset(43, y + 24), Offset(82, y), damage);
        }
        canvas.drawLine(const Offset(46, 69), const Offset(81, 119), damage);
        canvas.drawLine(const Offset(48, 108), const Offset(77, 123), damage);
      case _Condition.cracked:
        damage
          ..color = colors.red
          ..strokeWidth = 2.3;
        final cracks = Path()
          ..moveTo(87, 40)
          ..lineTo(69, 62)
          ..lineTo(77, 83)
          ..lineTo(57, 101)
          ..lineTo(63, 121)
          ..lineTo(50, 140)
          ..moveTo(69, 62)
          ..lineTo(53, 59)
          ..lineTo(36, 40)
          ..moveTo(77, 83)
          ..lineTo(91, 94)
          ..moveTo(57, 101)
          ..lineTo(44, 96)
          ..lineTo(36, 104);
        canvas.drawPath(cracks, damage);
      case _Condition.notWorking:
        // Broken display bands suggest a fault without equating screen-off to damage.
        damage.color = colors.red;
        canvas.drawLine(const Offset(47, 40), const Offset(47, 119), damage);
        canvas.drawLine(const Offset(53, 62), const Offset(53, 122), damage);
        canvas.drawLine(const Offset(81, 37), const Offset(81, 114), damage);
        canvas.drawPath(
          Path()
            ..moveTo(38, 78)
            ..lineTo(57, 78)
            ..lineTo(57, 88)
            ..lineTo(91, 88),
          damage..strokeWidth = 5,
        );
      case _Condition.dented:
        canvas.drawPath(
          Path()
            ..moveTo(39, 81)
            ..quadraticBezierTo(51, 93, 39, 105),
          damage..strokeWidth = 2.5,
        );
    }
    canvas.restore();

    if (framed) {
      final frame = Path()
        ..moveTo(27, 4)
        ..lineTo(16, 4)
        ..lineTo(16, 17)
        ..moveTo(101, 4)
        ..lineTo(112, 4)
        ..lineTo(112, 17)
        ..moveTo(16, 143)
        ..lineTo(16, 156)
        ..lineTo(27, 156)
        ..moveTo(101, 156)
        ..lineTo(112, 156)
        ..lineTo(112, 143);
      canvas.drawPath(frame, outline..color = colors.green);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PhonePainter oldDelegate) =>
      oldDelegate.condition != condition ||
      oldDelegate.body != body ||
      oldDelegate.framed != framed ||
      oldDelegate.colors != colors;
}
