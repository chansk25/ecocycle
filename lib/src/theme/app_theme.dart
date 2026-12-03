import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

class AppColors {
  const AppColors._();

  static const bg = Color(0xFFEFF7F4);
  static const bgTop = Color(0xFFF8FCFA);
  static const ink = Color(0xFF071B22);
  static const muted = Color(0xFF627780);
  static const line = Color(0xFFD7E6E1);
  static const lineSoft = Color(0xFFE6F0EC);
  static const panel = Color(0xFFFFFFFF);
  static const field = Color(0xFFF7FBF9);
  static const green = Color(0xFF007C54);
  static const greenDeep = Color(0xFF05714F);
  static const green2 = Color(0xFF16835F);
  static const greenSoft = Color(0xFFD8F5E8);
  static const amber = Color(0xFFE0A126);
  static const amberSoft = Color(0xFFFFEFCF);
  static const blue = Color(0xFF2367B5);
  static const blueDeep = Color(0xFF1F5FB0);
  static const blueSoft = Color(0xFFE6F0FF);
  static const red = Color(0xFFD95757);
  static const redSoft = Color(0xFFFFF0F0);
  static const purple = Color(0xFF7557C8);
}

/// Corner radii shared by every surface so cards, buttons and fields line up.
class AppRadii {
  const AppRadii._();

  static const double sm = 10;
  static const double md = 14;
  static const double lg = 18;
  static const double xl = 24;

  /// Large panes: the hero, the sign-in form and the service cards.
  static const double pane = 28;
  static const double pill = 999;
}

/// Layered box shadows: a tight contact shadow plus a soft ambient one.
class AppShadows {
  const AppShadows._();

  static const card = [
    BoxShadow(color: Color(0x0A071B22), blurRadius: 2, offset: Offset(0, 1)),
    BoxShadow(
      color: Color(0x0F071B22),
      blurRadius: 24,
      spreadRadius: -6,
      offset: Offset(0, 10),
    ),
  ];

  static const raised = [
    BoxShadow(color: Color(0x0D071B22), blurRadius: 4, offset: Offset(0, 2)),
    BoxShadow(
      color: Color(0x1A071B22),
      blurRadius: 32,
      spreadRadius: -8,
      offset: Offset(0, 16),
    ),
  ];

  static const pressed = [
    BoxShadow(color: Color(0x0D071B22), blurRadius: 2, offset: Offset(0, 1)),
    BoxShadow(
      color: Color(0x0A071B22),
      blurRadius: 10,
      spreadRadius: -4,
      offset: Offset(0, 4),
    ),
  ];

  static const nav = [
    BoxShadow(
      color: Color(0x12071B22),
      blurRadius: 24,
      spreadRadius: -6,
      offset: Offset(0, -6),
    ),
  ];

  /// Coloured glow for primary actions and hero surfaces.
  static List<BoxShadow> glow(Color color, {double strength = 1}) => [
    BoxShadow(
      color: color.withValues(alpha: 0.30 * strength),
      blurRadius: 20,
      spreadRadius: -4,
      offset: const Offset(0, 10),
    ),
    BoxShadow(
      color: color.withValues(alpha: 0.18 * strength),
      blurRadius: 4,
      offset: const Offset(0, 2),
    ),
  ];
}

class AppGradients {
  const AppGradients._();

  static const brand = LinearGradient(
    colors: [AppColors.green, AppColors.greenDeep],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}

class AppMotion {
  const AppMotion._();

  static const fast = Duration(milliseconds: 140);
  static const medium = Duration(milliseconds: 240);
  static const slow = Duration(milliseconds: 420);
  static const curve = Curves.easeOutCubic;

  static Duration of(BuildContext context, Duration duration) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false
      ? Duration.zero
      : duration;
}

/// Type roles. Headings use the bundled display face; a label is the small
/// tracked caption that names the content next to it, so the two never read
/// as the same kind of text.
class AppType {
  const AppType._();

  static const display = 'PlusJakartaSans';

  static TextStyle heading({
    required double size,
    FontWeight weight = FontWeight.w700,
    Color? color,
    double height = 1.2,
    double? letterSpacing,
  }) => TextStyle(
    fontFamily: display,
    fontFamilyFallback: const ['Roboto'],
    fontSize: size,
    fontWeight: weight,
    // The bundled file is a variable font; set its weight axis explicitly.
    fontVariations: [FontVariation('wght', weight.value.toDouble())],
    color: color,
    height: height,
    letterSpacing: letterSpacing ?? (size >= 22 ? -0.4 : -0.1),
  );

  static TextStyle label(
    BuildContext context, {
    Color? color,
    double size = 13,
  }) => TextStyle(
    fontFamily: 'Roboto',
    fontSize: size,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.1,
    height: 1.3,
    color: color ?? context.accentDeep,
  );
}

/// Semantic colours interpolate with AnimatedTheme; no global mutable palette.
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette(this.values);
  final Map<String, Color> values;
  Color get bg => values['bg']!;
  Color get bgTop => values['bgTop']!;
  Color get ink => values['ink']!;
  Color get muted => values['muted']!;
  Color get line => values['line']!;
  Color get lineSoft => values['lineSoft']!;
  Color get panel => values['panel']!;
  Color get field => values['field']!;
  Color get green => values['green']!;
  Color get greenDeep => values['greenDeep']!;
  Color get green2 => values['green2']!;
  Color get greenSoft => values['greenSoft']!;
  Color get blue => values['blue']!;
  Color get blueDeep => values['blueDeep']!;
  Color get blueSoft => values['blueSoft']!;
  Color get amber => values['amber']!;
  Color get amberSoft => values['amberSoft']!;
  Color get rewardBalance => values['rewardBalance']!;
  Color get red => values['red']!;
  Color get redSoft => values['redSoft']!;
  Color get purple => values['purple']!;
  static const light = AppPalette({
    'bg': Color(0xFFF1F7F4),
    'bgTop': Color(0xFFF9FCFA),
    'ink': Color(0xFF112C24),
    'muted': Color(0xFF526B61),
    'line': Color(0xFF9DB5A9),
    'lineSoft': Color(0xFFDCE8E0),
    'panel': Color(0xFFFFFFFF),
    'field': Color(0xFFF5F9F6),
    'green': Color(0xFF007C54),
    'greenDeep': Color(0xFF005F40),
    'green2': Color(0xFF16835F),
    'greenSoft': Color(0xFFDCF3E6),
    'blue': Color(0xFF2367B5),
    'blueDeep': Color(0xFF184F92),
    'blueSoft': Color(0xFFE7F0FD),
    'amber': Color(0xFF875800),
    'amberSoft': Color(0xFFFFF0CE),
    'rewardBalance': Color(0xFFFFFDF8),
    'red': Color(0xFFB43D48),
    'redSoft': Color(0xFFFCEAEC),
    'purple': Color(0xFF6944B4),
  });
  static const dark = AppPalette({
    'bg': Color(0xFF0D1714),
    'bgTop': Color(0xFF111F1A),
    'ink': Color(0xFFEDF7F1),
    'muted': Color(0xFFA9C2B6),
    'line': Color(0xFF527064),
    'lineSoft': Color(0xFF2D4539),
    'panel': Color(0xFF182A22),
    'field': Color(0xFF12231B),
    'green': Color(0xFF6BE3B3),
    'greenDeep': Color(0xFF91EFCA),
    'green2': Color(0xFF6BE3B3),
    'greenSoft': Color(0xFF193F30),
    'blue': Color(0xFF8FC1FF),
    'blueDeep': Color(0xFFAED2FF),
    'blueSoft': Color(0xFF20364E),
    'amber': Color(0xFFF4CB79),
    'amberSoft': Color(0xFF44351B),
    'rewardBalance': Color(0xFF3F4D44),
    'red': Color(0xFFFFABB2),
    'redSoft': Color(0xFF48292F),
    'purple': Color(0xFFC8B2FF),
  });

  Color tone(Color color) {
    if (color == AppColors.green) return green;
    if (color == AppColors.greenDeep) return greenDeep;
    if (color == AppColors.green2) return green2;
    if (color == AppColors.blue) return blue;
    if (color == AppColors.blueDeep) return blueDeep;
    if (color == AppColors.amber) return amber;
    if (color == AppColors.red) return red;
    if (color == AppColors.purple) return purple;
    if (color == AppColors.ink) return ink;
    if (color == AppColors.muted) return muted;
    return color;
  }

  @override
  AppPalette copyWith({Map<String, Color>? values}) =>
      AppPalette(values ?? this.values);
  @override
  AppPalette lerp(covariant AppPalette? other, double t) => other == null
      ? this
      : AppPalette({
          for (final key in values.keys)
            key: Color.lerp(values[key], other.values[key], t)!,
        });
}

extension EcoThemeContext on BuildContext {
  Color get accent => Theme.of(this).colorScheme.primary;
  Color get accentSoft => Theme.of(this).colorScheme.primaryContainer;
  Color get accentDeep => Theme.of(this).colorScheme.onPrimaryContainer;
  Color get headingColor =>
      Theme.of(this).appBarTheme.titleTextStyle?.color ?? colors.ink;

  AppPalette get colors =>
      Theme.of(this).extension<AppPalette>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? AppPalette.dark
          : AppPalette.light);
}

class AppTheme {
  const AppTheme._();
  static ThemeData get light => _build(Brightness.light);
  static ThemeData get dark => _build(Brightness.dark);
  static final smartBinLight = _build(Brightness.light, smartBin: true);
  static final smartBinDark = _build(Brightness.dark, smartBin: true);
  static ThemeData _build(Brightness brightness, {bool smartBin = false}) {
    final dark = brightness == Brightness.dark;
    final p = dark ? AppPalette.dark : AppPalette.light;
    final accent = p.green;
    final accentDeep = p.greenDeep;
    final accentSoft = p.greenSoft;
    final heading = p.ink;
    final onAction = dark ? const Color(0xFF072D20) : Colors.white;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: AppColors.green,
          brightness: brightness,
        ).copyWith(
          primary: accent,
          onPrimary: onAction,
          primaryContainer: accentSoft,
          onPrimaryContainer: accentDeep,
          secondary: p.blue,
          onSecondary: dark ? const Color(0xFF09233D) : Colors.white,
          secondaryContainer: p.blueSoft,
          onSecondaryContainer: p.blue,
          surface: p.panel,
          onSurface: p.ink,
          onSurfaceVariant: p.muted,
          surfaceContainerLowest: p.bg,
          surfaceContainerLow: p.field,
          surfaceContainer: p.panel,
          surfaceContainerHigh: p.field,
          surfaceContainerHighest: p.lineSoft,
          outline: p.line,
          outlineVariant: p.lineSoft,
          error: p.red,
          onError: dark ? const Color(0xFF3D1018) : Colors.white,
          errorContainer: p.redSoft,
          onErrorContainer: p.red,
        );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.md),
    );
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: 'Roboto',
    );
    return base.copyWith(
      extensions: [p],
      scaffoldBackgroundColor: p.bg,
      canvasColor: p.panel,
      textTheme: base.textTheme
          .copyWith(
            headlineSmall: base.textTheme.headlineSmall?.copyWith(height: 1.25),
            titleLarge: base.textTheme.titleLarge?.copyWith(height: 1.3),
            titleMedium: base.textTheme.titleMedium?.copyWith(height: 1.35),
            titleSmall: base.textTheme.titleSmall?.copyWith(height: 1.35),
            bodyLarge: base.textTheme.bodyLarge?.copyWith(height: 1.45),
            bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.45),
            bodySmall: base.textTheme.bodySmall?.copyWith(height: 1.5),
            labelLarge: base.textTheme.labelLarge?.copyWith(height: 1.3),
            labelMedium: base.textTheme.labelMedium?.copyWith(height: 1.35),
            labelSmall: base.textTheme.labelSmall?.copyWith(height: 1.35),
          )
          .apply(bodyColor: p.ink, displayColor: heading),
      iconTheme: IconThemeData(color: p.ink),
      disabledColor: p.muted.withValues(alpha: .65),
      splashFactory: InkSparkle.splashFactory,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.fuchsia: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        backgroundColor: p.bg,
        foregroundColor: p.ink,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          fontFamily: 'Roboto',
          color: heading,
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        backgroundColor: p.panel,
        elevation: 0,
        indicatorColor: accentSoft,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontFamily: 'Roboto',
            fontSize: 11,
            color: states.contains(WidgetState.selected) ? accent : p.muted,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: p.panel,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        clipBehavior: Clip.antiAlias,
        color: p.panel,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          side: BorderSide(color: p.lineSoft),
        ),
      ),
      dividerTheme: DividerThemeData(color: p.lineSoft, space: 1),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.field,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 17,
        ),
        border: _border(p.line),
        enabledBorder: _border(p.line),
        focusedBorder: _border(accent, 1.8),
        errorBorder: _border(p.red),
        focusedErrorBorder: _border(p.red, 1.8),
        alignLabelWithHint: true,
        labelStyle: TextStyle(
          color: p.muted,
          fontFamily: 'Roboto',
          height: 1.3,
        ),
        hintStyle: TextStyle(
          color: p.muted,
          fontFamily: 'Roboto',
          height: 1.45,
        ),
        helperStyle: TextStyle(
          color: p.muted,
          fontFamily: 'Roboto',
          fontSize: 12,
          height: 1.45,
        ),
        counterStyle: TextStyle(
          color: p.muted,
          fontFamily: 'Roboto',
          fontSize: 12,
          height: 1.45,
        ),
        errorStyle: TextStyle(
          color: p.red,
          fontFamily: 'Roboto',
          fontSize: 12,
          height: 1.45,
        ),
        errorMaxLines: 4,
        helperMaxLines: 4,
        prefixIconColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.focused) ? accent : p.muted,
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: accent,
        selectionColor: accent.withValues(alpha: .24),
        selectionHandleColor: accent,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size.fromHeight(52)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.disabled) ? p.lineSoft : accent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.disabled) ? p.muted : onAction,
          ),
          shape: WidgetStatePropertyAll(shape),
          elevation: const WidgetStatePropertyAll(0),
          animationDuration: AppMotion.fast,
          textStyle: const WidgetStatePropertyAll(
            TextStyle(
              fontFamily: 'Roboto',
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(50),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          backgroundColor: Colors.transparent,
          foregroundColor: smartBin ? accent : p.ink,
          side: BorderSide(color: p.line),
          shape: shape,
          textStyle: const TextStyle(
            fontFamily: 'Roboto',
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: accent,
          textStyle: const TextStyle(
            fontFamily: 'Roboto',
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
          shape: shape,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: p.ink, shape: shape),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: p.panel,
        foregroundColor: accent,
        elevation: 2,
        shape: shape,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? accentSoft : p.panel,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? accentDeep : p.ink,
          ),
          side: WidgetStatePropertyAll(BorderSide(color: p.line)),
          shape: WidgetStatePropertyAll(shape),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.panel,
        selectedColor: accentSoft,
        side: BorderSide(color: p.lineSoft),
        labelStyle: TextStyle(
          fontFamily: 'Roboto',
          color: p.ink,
          fontWeight: FontWeight.w600,
        ),
        checkmarkColor: accentDeep,
        shape: const StadiumBorder(),
      ),
      listTileTheme: ListTileThemeData(
        textColor: p.ink,
        iconColor: p.muted,
        // A press on a row is rounded like the controls around it, never a
        // square patch inside a rounded card.
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        // A row's title reads as content and its subtitle as a quieter note,
        // instead of two lines of the same plain body text.
        titleTextStyle: TextStyle(
          fontFamily: 'Roboto',
          fontSize: 15,
          height: 1.35,
          fontWeight: FontWeight.w600,
          color: p.ink,
        ),
        subtitleTextStyle: TextStyle(
          fontFamily: 'Roboto',
          fontSize: 13,
          height: 1.4,
          color: p.muted,
        ),
      ),
      expansionTileTheme: ExpansionTileThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        collapsedShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        clipBehavior: Clip.antiAlias,
        backgroundColor: p.field,
        collapsedBackgroundColor: p.field,
        collapsedTextColor: p.ink,
        textColor: p.ink,
        collapsedIconColor: p.muted,
        iconColor: accent,
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        childrenPadding: const EdgeInsets.fromLTRB(14, 2, 14, 14),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.panel,
        surfaceTintColor: Colors.transparent,
        elevation: 12,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
          side: BorderSide(color: p.lineSoft),
        ),
        titleTextStyle: TextStyle(
          fontFamily: 'Roboto',
          color: p.ink,
          fontSize: 21,
          fontWeight: FontWeight.w800,
        ),
        contentTextStyle: TextStyle(
          fontFamily: 'Roboto',
          color: p.ink,
          fontSize: 15,
          height: 1.5,
        ),
        actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.panel,
        modalBackgroundColor: p.panel,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadii.xl),
          ),
        ),
      ),
      buttonTheme: const ButtonThemeData(alignedDropdown: true),
      popupMenuTheme: PopupMenuThemeData(
        color: p.panel,
        surfaceTintColor: Colors.transparent,
        textStyle: TextStyle(color: p.ink, fontFamily: 'Roboto'),
        shape: shape,
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        textStyle: TextStyle(color: p.ink),
        menuStyle: MenuStyle(backgroundColor: WidgetStatePropertyAll(p.panel)),
      ),
      tooltipTheme: TooltipThemeData(
        textStyle: TextStyle(color: p.panel, fontFamily: 'Roboto'),
        decoration: BoxDecoration(
          color: p.ink,
          borderRadius: BorderRadius.circular(AppRadii.sm),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: accent,
        linearTrackColor: p.lineSoft,
      ),
    );
  }

  static final _customer = Expando<ThemeData>();

  /// Controls for customer pages, layered over [base]: inset wells for text
  /// fields, a filled segmented control and softer secondary buttons, so
  /// every form matches the sign-in screen. The staff consoles keep [base].
  static ThemeData customer(ThemeData base) =>
      _customer[base] ??= _customerOverlay(base);

  static ThemeData _customerOverlay(ThemeData base) {
    final p = base.extension<AppPalette>() ?? AppPalette.light;
    final dark = base.brightness == Brightness.dark;
    final accent = base.colorScheme.primary;
    final well = dark
        ? Colors.white.withValues(alpha: .07)
        : p.ink.withValues(alpha: .05);
    final control = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.md + 2),
    );
    return base.copyWith(
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        fillColor: well,
        // A hairline keeps a floating label seated on the field's edge.
        border: _border(p.lineSoft),
        enabledBorder: _border(p.lineSoft),
        disabledBorder: _border(p.lineSoft),
        focusedBorder: _border(accent, 1.8),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? accent : well,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected)
                ? base.colorScheme.onPrimary
                : p.ink,
          ),
          side: const WidgetStatePropertyAll(
            BorderSide(color: Colors.transparent),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: base.filledButtonTheme.style?.copyWith(
          shape: WidgetStatePropertyAll(control),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: base.outlinedButtonTheme.style?.copyWith(
          shape: WidgetStatePropertyAll(control),
          backgroundColor: WidgetStatePropertyAll(
            dark
                ? Colors.white.withValues(alpha: .05)
                : Colors.white.withValues(alpha: .55),
          ),
          side: WidgetStatePropertyAll(BorderSide(color: p.lineSoft)),
        ),
      ),
    );
  }

  static OutlineInputBorder _border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.md),
        borderSide: BorderSide(color: color, width: width),
      );
}
