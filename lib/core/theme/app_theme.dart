import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The app's palette, from the Ambox logo: maroon brand and main actions, gold lines and
/// highlights, white bars. One colour per status.
class AppColors {
  const AppColors._();

  static const primary = Color(0xFF7E1019); // logo maroon: titles, buttons, menu, links, selection
  static const primaryDark = Color(0xFF5C0A12);
  static const primaryLight = Color(0xFFFBF1E3); // selected rows, scan field

  /// Main action buttons, and the text on them.
  static const accent = primary;
  static const onAccent = Colors.white;

  /// Logo gold: lines and the open menu item. Text on it is [textPrimary].
  static const gold = Color(0xFFD9A04A);

  /// The same gold, dark enough for icons and marks on white.
  static const goldDark = Color(0xFFA86E1C);

  static const surface = Colors.white;
  static const background = Color(0xFFFAF7F4);
  static const textPrimary = Color(0xFF2A1A1A);
  static const textSecondary = Color(0xFF6F6462);
  static const border = Color(0xFFECE4DD);

  /// Inset fill: progress tracks and pressed rows.
  static const field = Color(0xFFF3ECE5);
  static const shadow = Color(0x402A1A1A);
  static const cardShadow = [BoxShadow(color: Color(0x0F2A1A1A), blurRadius: 6, offset: Offset(0, 2))];

  static const success = Color(0xFF16A34A); // delivered
  static const info = Color(0xFF2563EB); // in transit
  static const danger = Color(0xFFDC2626); // failed, cancelled
  /// Booked, created, cancelled: maroon would look like [danger].
  static const neutral = Color(0xFF6F6462);

  /// Pending. Fills, borders and big marks only: as text on white use [warning].
  static const amber = Color(0xFFF59E0B);

  /// The same amber, dark enough to read as text on white.
  static const warning = Color(0xFFB45309);

  // Per-operation colours: each name maps onto the palette above.
  static const indigo = info;
  static const purple = primary;
  static const teal = success;
  static const orange = goldDark;
  static const cyan = info;
  static const pink = goldDark;
  static const green = success;

  // Side menu: maroon panel, the open page in gold.
  static const sidebarText = Colors.white;
  static const sidebarPillBg = gold;
  static const sidebarPillFg = textPrimary;
  static const sidebarInset = Color(0x1FFFFFFF);
  static const sidebarPressed = Color(0x1FFFFFFF);
  static const focusRing = gold;

  /// Gold line under the white top bars.
  static const barLine = Border(bottom: BorderSide(color: gold, width: 2));
  static const scrim = Color(0x732A1A1A);

  /// Pale fill behind [c], for badges and icon wells.
  static Color tint(Color c) => (c == warning ? amber : c).withValues(alpha: 0.12);

  /// [c] dark enough for small text on its own [tint].
  static Color onTint(Color c) => c == success ? const Color(0xFF15803D) : c;
}

class AppTheme {
  const AppTheme._();

  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.primary,
      primary: AppColors.primary,
      onPrimary: Colors.white,
      secondary: AppColors.accent,
      onSecondary: AppColors.onAccent,
      secondaryContainer: AppColors.primaryLight,
      onSecondaryContainer: AppColors.primary,
      surface: AppColors.surface,
      error: AppColors.danger,
    );
    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
    return base.copyWith(
      scaffoldBackgroundColor: AppColors.background,
      textTheme: base.textTheme.apply(bodyColor: AppColors.textPrimary, displayColor: AppColors.textPrimary),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.primary,
        surfaceTintColor: Colors.transparent,
        shape: AppColors.barLine,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: 'Roboto',
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: AppColors.primary,
        ),
        systemOverlayStyle: SystemUiOverlayStyle.dark,
      ),
      cardTheme: CardThemeData(
        color: AppColors.surface,
        elevation: 1.5,
        shadowColor: AppColors.shadow,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: AppColors.border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        labelStyle: const TextStyle(color: AppColors.textSecondary),
        floatingLabelStyle: WidgetStateTextStyle.resolveWith(
          (s) => TextStyle(
            color: s.contains(WidgetState.error)
                ? AppColors.danger
                : s.contains(WidgetState.focused)
                ? AppColors.primary
                : AppColors.textSecondary,
            fontWeight: FontWeight.w600,
          ),
        ),
        prefixIconColor: AppColors.textSecondary,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.border, width: 1.5),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.primary, width: 1.6),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.danger),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.danger, width: 1.6),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          color: AppColors.textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.w800,
        ),
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: AppColors.primary,
        unselectedLabelColor: AppColors.textSecondary,
        indicatorColor: AppColors.primary,
        dividerColor: Colors.transparent,
        labelStyle: TextStyle(fontWeight: FontWeight.w700),
      ),
      dividerTheme: const DividerThemeData(color: AppColors.border, space: 1, thickness: 1),
      chipTheme: base.chipTheme.copyWith(
        side: const BorderSide(color: AppColors.border),
        backgroundColor: AppColors.surface,
        selectedColor: AppColors.primaryLight,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: AppColors.field,
          selectedBackgroundColor: AppColors.primary,
          selectedForegroundColor: Colors.white,
          side: BorderSide.none,
          minimumSize: const Size.fromHeight(46),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          side: const BorderSide(color: AppColors.primary, width: 1.2),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: base.textTheme.labelLarge?.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: AppColors.accent,
        foregroundColor: AppColors.onAccent,
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      listTileTheme: const ListTileThemeData(iconColor: AppColors.textSecondary),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.accent,
          foregroundColor: AppColors.onAccent,
          minimumSize: const Size.fromHeight(52),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          // From the theme's text style so the button keeps the app font family.
          textStyle: base.textTheme.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.surface,
        indicatorColor: AppColors.primary.withValues(alpha: 0.14),
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(color: s.contains(WidgetState.selected) ? AppColors.primary : AppColors.textSecondary),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => TextStyle(
            fontSize: 12,
            fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
            color: s.contains(WidgetState.selected) ? AppColors.primary : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}
