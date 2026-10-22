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
  static const green = Color(0xFF079A6A);
  static const greenDeep = Color(0xFF05714F);
  static const green2 = Color(0xFF27B87F);
  static const greenSoft = Color(0xFFD8F5E8);
  static const amber = Color(0xFFE0A126);
  static const amberSoft = Color(0xFFFFEFCF);
  static const blue = Color(0xFF2F7DDA);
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

class AppTheme {
  const AppTheme._();

  static const _buttonShadow = Color(0xFF06402C);

  // Component text styles are standalone, so they name the family too.
  static const _fontFamily = 'Roboto';

  static ThemeData get light {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.green,
      brightness: Brightness.light,
    ).copyWith(primary: AppColors.green, error: AppColors.red);
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.md),
    );

    return ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: AppColors.bg,
      colorScheme: scheme,
      fontFamily: _fontFamily,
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
      appBarTheme: const AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        backgroundColor: AppColors.bg,
        foregroundColor: AppColors.ink,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          fontFamily: _fontFamily,
          color: AppColors.ink,
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        backgroundColor: Colors.white,
        elevation: 0,
        indicatorColor: AppColors.greenSoft,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontFamily: _fontFamily,
            fontSize: 11,
            height: 1.1,
            color: selected ? AppColors.green : AppColors.muted,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? AppColors.green : AppColors.muted,
            size: 22,
          );
        }),
      ),
      drawerTheme: const DrawerThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: AppColors.panel,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          side: const BorderSide(color: AppColors.lineSoft),
        ),
      ),
      dividerTheme: const DividerThemeData(color: AppColors.line, space: 1),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.field,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 17,
        ),
        border: _border(AppColors.line),
        enabledBorder: _border(AppColors.line),
        focusedBorder: _border(AppColors.green, 1.8),
        errorBorder: _border(AppColors.red),
        focusedErrorBorder: _border(AppColors.red, 1.8),
        labelStyle: const TextStyle(
          fontFamily: _fontFamily,
          color: AppColors.muted,
        ),
        hintStyle: const TextStyle(
          fontFamily: _fontFamily,
          color: AppColors.muted,
        ),
        prefixIconColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? AppColors.green
              : AppColors.muted,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size.fromHeight(54)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 20),
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? AppColors.line
                : AppColors.green,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? AppColors.muted
                : Colors.white,
          ),
          overlayColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.pressed)
                ? Colors.white.withValues(alpha: 0.16)
                : states.contains(WidgetState.hovered)
                ? Colors.white.withValues(alpha: 0.08)
                : null,
          ),
          elevation: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) return 0;
            if (states.contains(WidgetState.pressed)) return 1;
            if (states.contains(WidgetState.hovered)) return 7;
            return 3;
          }),
          shadowColor: const WidgetStatePropertyAll(_buttonShadow),
          animationDuration: AppMotion.fast,
          textStyle: const WidgetStatePropertyAll(
            TextStyle(
              fontFamily: _fontFamily,
              fontSize: 16,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.2,
            ),
          ),
          shape: WidgetStatePropertyAll(buttonShape),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size.fromHeight(52)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 18),
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? Colors.transparent
                : Colors.white,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? AppColors.muted
                : AppColors.ink,
          ),
          overlayColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.pressed) ||
                    states.contains(WidgetState.hovered)
                ? AppColors.greenSoft.withValues(alpha: 0.7)
                : null,
          ),
          side: WidgetStateProperty.resolveWith(
            (states) => BorderSide(
              color: states.contains(WidgetState.hovered)
                  ? AppColors.green.withValues(alpha: 0.5)
                  : AppColors.line,
              width: 1.2,
            ),
          ),
          elevation: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.hovered) ? 3 : 0,
          ),
          shadowColor: const WidgetStatePropertyAll(AppColors.ink),
          animationDuration: AppMotion.fast,
          textStyle: const WidgetStatePropertyAll(
            TextStyle(
              fontFamily: _fontFamily,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          shape: WidgetStatePropertyAll(buttonShape),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.green,
          textStyle: const TextStyle(
            fontFamily: _fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.sm),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: AppColors.ink,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: Colors.white,
        foregroundColor: AppColors.green,
        elevation: 3,
        hoverElevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? AppColors.greenSoft
                : Colors.white,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? AppColors.greenDeep
                : AppColors.ink,
          ),
          side: const WidgetStatePropertyAll(BorderSide(color: AppColors.line)),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontFamily: _fontFamily, fontWeight: FontWeight.w700),
          ),
          shape: WidgetStatePropertyAll(buttonShape),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: Colors.white,
        selectedColor: AppColors.greenSoft,
        side: const BorderSide(color: AppColors.line),
        labelStyle: const TextStyle(
          fontFamily: _fontFamily,
          color: AppColors.ink,
          fontWeight: FontWeight.w700,
        ),
        checkmarkColor: AppColors.greenDeep,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.pill),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: AppColors.muted,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        titleTextStyle: const TextStyle(
          fontFamily: _fontFamily,
          color: AppColors.ink,
          fontSize: 20,
          fontWeight: FontWeight.w800,
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadii.xl),
          ),
        ),
      ),
      // Fixed (not floating) so a snackbar never covers the action buttons
      // at the bottom of a form.
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: AppColors.ink,
        actionTextColor: AppColors.green2,
        contentTextStyle: TextStyle(
          fontFamily: _fontFamily,
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: AppColors.ink.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(AppRadii.sm),
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: AppColors.green,
        linearTrackColor: AppColors.lineSoft,
      ),
    );
  }

  static OutlineInputBorder _border(Color color, [double width = 1]) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadii.md),
      borderSide: BorderSide(color: color, width: width),
    );
  }
}
