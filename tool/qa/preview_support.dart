import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String previewDirectory(String group) {
  final root =
      Platform.environment['ECOCYCLE_QA_ARTIFACT_ROOT'] ??
      '${Directory.current.parent.path}/EcoCycle_Local_Artifacts';
  return '$root/$group';
}

/// Report captures: set ECOCYCLE_UI_HEIGHT (for example 844) and the phone
/// runners draw one phone screen instead of one tall page, then one more
/// capture per further screenful of the page (`-p2`, `-p3`, ...).
final double? previewViewportHeight = double.tryParse(
  Platform.environment['ECOCYCLE_UI_HEIGHT'] ?? '',
);

Size previewSize(Size normal) => previewViewportHeight == null
    ? normal
    : Size(normal.width, previewViewportHeight!);

double previewPixelRatio(double normal) =>
    previewViewportHeight == null ? normal : 2;

/// Report mode: opens [page] on top of an empty first screen, as the app opens
/// a page from a tab, so its app bar draws the back arrow.
Future<void> pushForReport(WidgetTester tester, Widget page) async {
  tester
      .state<NavigatorState>(find.byType(Navigator).first)
      .push(MaterialPageRoute<void>(builder: (_) => page));
  await tester.pumpAndSettle();
}

/// Runs [capture] for [name], and in report mode again after each screenful of
/// the longest vertical scroll view. The page ends where it started.
Future<void> captureScreenfuls(
  WidgetTester tester,
  String name,
  Future<void> Function(String name) capture,
) async {
  await capture(name);
  if (previewViewportHeight == null) return;
  // Looked up again for every screenful: a page may rebuild its scroll view.
  ScrollPosition? longest() {
    ScrollPosition? main;
    for (final state in tester.stateList<ScrollableState>(
      find.byType(Scrollable),
    )) {
      final position = state.position;
      if (position.axis != Axis.vertical || !position.hasContentDimensions) {
        continue;
      }
      if (main == null || position.maxScrollExtent > main.maxScrollExtent) {
        main = position;
      }
    }
    return main;
  }

  var main = longest();
  if (main == null || main.maxScrollExtent - main.pixels < 40) return;
  final start = main.pixels;
  for (var page = 2; page <= 6; page++) {
    main = longest();
    if (main == null || main.pixels >= main.maxScrollExtent - 1) break;
    main.jumpTo(
      math.min(main.pixels + main.viewportDimension - 90, main.maxScrollExtent),
    );
    await tester.pumpAndSettle();
    await capture('$name-p$page');
  }
  longest()?.jumpTo(start);
  await tester.pumpAndSettle();
}

/// Read the SDK this checkout actually resolved, including FVM and custom SDKs.
Future<void> loadPreviewFonts() async {
  final config = File('.dart_tool/package_config.json').absolute;
  final packages =
      (jsonDecode(await config.readAsString()) as Map)['packages'] as List;
  final flutter = packages.firstWhere((p) => p['name'] == 'flutter');
  final package = config.uri.resolve(flutter['rootUri'] as String);
  final sdkPackage = Directory.fromUri(package);
  final fonts = Directory(
    '${sdkPackage.parent.parent.path}/bin/cache/artifacts/material_fonts',
  );
  for (final family in ['Roboto', 'Ahem']) {
    final loader = FontLoader(family);
    for (final face in ['regular', 'medium', 'bold', 'black']) {
      loader.addFont(
        File(
          '${fonts.path}/roboto-$face.ttf',
        ).readAsBytes().then(ByteData.sublistView),
      );
    }
    await loader.load();
  }
  await (FontLoader('MaterialIcons')..addFont(
        File(
          '${fonts.path}/materialicons-regular.otf',
        ).readAsBytes().then(ByteData.sublistView),
      ))
      .load();
  await (FontLoader(
    'PlusJakartaSans',
  )..addFont(rootBundle.load('assets/fonts/PlusJakartaSans.ttf'))).load();
  await (FontLoader('packages/flutter_boxicons/Boxicons')..addFont(
        rootBundle.load('packages/flutter_boxicons/fonts/Boxicons.ttf'),
      ))
      .load();
}

class _Visual {
  _Visual(this.box, this.rect, this.label);
  final bool box;
  final Rect rect;
  final String label;
}

/// Where a line of text sits right against a button, field or filled box in a
/// column or list, with less than [gap] logical pixels between them. Each
/// entry names the two neighbours, top first.
List<String> crampedSpots(RenderObject root, {double gap = 6}) {
  Rect rectOf(RenderBox node) => MatrixUtils.transformRect(
    node.getTransformTo(null),
    Offset.zero & node.size,
  );

  String textIn(RenderObject node) {
    var text = '';
    void find(RenderObject child) {
      if (text.isNotEmpty) return;
      if (child is RenderParagraph) {
        final plain = child.text.toPlainText().trim();
        // Icons are private-use glyphs, not words.
        if (plain.runes.any((rune) => rune < 0xE000)) text = plain;
      }
      child.visitChildren(find);
    }

    find(node);
    return text.length > 36 ? '${text.substring(0, 36)}…' : text;
  }

  bool paints(RenderObject node) {
    if (node.runtimeType.toString() == '_RenderDecoration') return true;
    if (node is RenderDecoratedBox) {
      final decoration = node.decoration;
      if (decoration is ShapeDecoration) return true;
      return decoration is BoxDecoration &&
          ((decoration.color?.a ?? 0) > .05 ||
              decoration.gradient != null ||
              decoration.image != null ||
              (decoration.border?.top.width ?? 0) > 0 &&
                  (decoration.border?.bottom.width ?? 0) > 0);
    }
    if (node is RenderPhysicalModel) return node.color.a > .05;
    if (node is RenderPhysicalShape) {
      if (node.color.a > .05) return true;
      final clipper = node.clipper;
      if (clipper is ShapeBorderClipper) {
        final shape = clipper.shape;
        return shape is OutlinedBorder &&
            shape.side.style != BorderStyle.none &&
            shape.side.width > 0;
      }
    }
    return false;
  }

  List<_Visual> visuals(RenderObject node) {
    final found = <_Visual>[];
    void walk(RenderObject child) {
      if (child is RenderOffstage && child.offstage) return;
      if (child is RenderOpacity && child.opacity == 0) return;
      if (child is! RenderBox || !child.hasSize || child.size.isEmpty) {
        if (child is! RenderBox) child.visitChildren(walk);
        return;
      }
      if (paints(child)) {
        // A hairline is a divider, not a box.
        if (child.size.height > 6) {
          found.add(_Visual(true, rectOf(child), textIn(child)));
        }
        return;
      }
      if (child is RenderParagraph || child is RenderEditable) {
        found.add(_Visual(false, rectOf(child), textIn(child)));
        return;
      }
      child.visitChildren(walk);
    }

    walk(node);
    return found;
  }

  final spots = <String>{};
  void check(List<RenderObject> children) {
    _Visual? above;
    for (final child in children) {
      final inside = visuals(child);
      if (inside.isEmpty) continue;
      final top = inside.reduce((a, b) => a.rect.top <= b.rect.top ? a : b);
      final previous = above;
      if (previous != null &&
          previous.box != top.box &&
          top.rect.top - previous.rect.bottom < gap &&
          top.rect.top - previous.rect.bottom > -2 &&
          previous.rect.overlaps(
            top.rect.translate(0, previous.rect.bottom - top.rect.top - 1),
          )) {
        final space = (top.rect.top - previous.rect.bottom).toStringAsFixed(0);
        String name(_Visual v) =>
            '${v.box ? '[box] ' : ''}${v.label.isEmpty ? '(no text)' : v.label}';
        spots.add('${name(previous)}  ↕$space  ${name(top)}');
      }
      above = inside.reduce((a, b) => a.rect.bottom >= b.rect.bottom ? a : b);
    }
  }

  void visit(RenderObject node) {
    if (node is RenderOffstage && node.offstage) return;
    if ((node is RenderFlex && node.direction == Axis.vertical) ||
        node is RenderSliverMultiBoxAdaptor) {
      final children = <RenderObject>[];
      node.visitChildren(children.add);
      check(children);
    }
    node.visitChildren(visit);
  }

  visit(root);
  return spots.toList();
}

/// Adds what [crampedSpots] finds on the current page to `cramped.txt` in
/// [folder], under the capture's [name].
void noteCrampedSpots(RenderObject root, String folder, String name) {
  final spots = crampedSpots(root);
  if (spots.isEmpty) return;
  Directory(folder).createSync(recursive: true);
  File('$folder/cramped.txt').writeAsStringSync(
    '$name\n${spots.map((spot) => '  $spot').join('\n')}\n',
    mode: FileMode.append,
  );
}
