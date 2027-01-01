import 'package:material_ui/material_ui.dart';

import '../logic/fee_calculator.dart';

/// Semantic colours shared by the grid, badges and PDFs.
///
/// Option 3 "Fee Dashboard (Dark Teal)" palette, matching the homepage
/// teal/gold family: deep teal-black backgrounds, teal + gold accents,
/// green = paid, amber = pending, red/rose = due.
class AppColors {
  const AppColors._();

  /// Page background (deep teal-black).
  static const Color background = Color(0xFF04120E);

  /// Slightly raised background for app bars / nav.
  static const Color backgroundRaised = Color(0xFF07271F);

  /// Glassy card surface.
  static const Color card = Color(0xFF0A2A20);
  static const Color cardBorder = Color(0xFF14532D);
  static const Color inputFill = Color(0xFF0D2F24);

  static const Color teal = Color(0xFF00695C);
  static const Color tealDark = Color(0xFF004D40);
  static const Color tealBright = Color(0xFF2EC4A6);
  static const Color gold = Color(0xFFE69F1F);
  static const Color goldTint = Color(0xFFFFE1A8);

  static const Color textPrimary = Color(0xFFF2F7F4);
  static const Color textMuted = Color(0xFF9DB8AD);

  static const Color paid = Color(0xFF34D399);
  static const Color partial = Color(0xFFF5A623);
  static const Color due = Color(0xFFFB7185);
  static const Color notEnrolled = Color(0xFF6B7F76);

  /// Enrolled but not billable yet (postpaid: due from next month).
  static const Color upcoming = Color(0xFF60A5FA);
  static const Color upcomingTint = Color(0xFF12314D);

  static Color forStatus(MonthStatus status) {
    switch (status) {
      case MonthStatus.paid:
        return paid;
      case MonthStatus.partial:
        return partial;
      case MonthStatus.unpaid:
        return due;
      case MonthStatus.notEnrolled:
        return notEnrolled;
    }
  }

  static Color tintForStatus(MonthStatus status) {
    switch (status) {
      case MonthStatus.paid:
        return paid.withValues(alpha: 0.16);
      case MonthStatus.partial:
        return partial.withValues(alpha: 0.16);
      case MonthStatus.unpaid:
        return due.withValues(alpha: 0.16);
      case MonthStatus.notEnrolled:
        return notEnrolled.withValues(alpha: 0.14);
    }
  }
}

ThemeData buildAppTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: AppColors.tealBright,
    onPrimary: Color(0xFF03231B),
    primaryContainer: AppColors.tealDark,
    onPrimaryContainer: Color(0xFFD9F5EC),
    secondary: AppColors.gold,
    onSecondary: Color(0xFF231600),
    secondaryContainer: Color(0xFF4A3405),
    onSecondaryContainer: AppColors.goldTint,
    tertiary: AppColors.gold,
    onTertiary: Color(0xFF231600),
    tertiaryContainer: Color(0xFF4A3405),
    onTertiaryContainer: AppColors.goldTint,
    error: AppColors.due,
    onError: Color(0xFF2B0A10),
    errorContainer: Color(0xFF4C1220),
    onErrorContainer: Color(0xFFFFD9DE),
    surface: AppColors.background,
    onSurface: AppColors.textPrimary,
    onSurfaceVariant: AppColors.textMuted,
    outline: Color(0xFF2A4A3E),
    outlineVariant: Color(0xFF1C3A30),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: Color(0xFFE6F2EE),
    onInverseSurface: Color(0xFF17201D),
    inversePrimary: AppColors.teal,
    surfaceTint: Colors.transparent,
    surfaceContainerLowest: AppColors.background,
    surfaceContainerLow: AppColors.backgroundRaised,
    surfaceContainer: AppColors.card,
    surfaceContainerHigh: Color(0xFF0E3528),
    surfaceContainerHighest: Color(0xFF123D2E),
  );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: const BorderSide(color: AppColors.cardBorder),
  );
  final pill = RoundedRectangleBorder(borderRadius: BorderRadius.circular(28));

  return base.copyWith(
    scaffoldBackgroundColor: AppColors.background,
    canvasColor: AppColors.background,
    appBarTheme: AppBarThemeData(
      backgroundColor: AppColors.background,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w800,
        color: scheme.onSurface,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: AppColors.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: AppColors.tealBright.withValues(alpha: 0.18)),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: AppColors.inputFill,
      hintStyle: const TextStyle(color: AppColors.textMuted),
      labelStyle: const TextStyle(color: AppColors.textMuted),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: const BorderSide(color: AppColors.gold, width: 1.6),
      ),
      errorBorder: border.copyWith(
        borderSide: BorderSide(color: scheme.error, width: 1.2),
      ),
      focusedErrorBorder: border.copyWith(
        borderSide: BorderSide(color: scheme.error, width: 1.6),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        backgroundColor: AppColors.gold,
        foregroundColor: const Color(0xFF231600),
        disabledBackgroundColor: AppColors.gold.withValues(alpha: 0.35),
        disabledForegroundColor: const Color(0xFF231600),
        shape: pill,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        foregroundColor: AppColors.gold,
        side: const BorderSide(color: AppColors.gold, width: 1.4),
        shape: pill,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.tealBright,
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: AppColors.gold,
      foregroundColor: Color(0xFF231600),
      elevation: 4,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.backgroundRaised,
      surfaceTintColor: Colors.transparent,
      indicatorColor: AppColors.teal.withValues(alpha: 0.55),
      elevation: 0,
      height: 68,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? AppColors.tealBright
              : AppColors.textMuted,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 12,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
          color: states.contains(WidgetState.selected)
              ? AppColors.tealBright
              : AppColors.textMuted,
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.card,
      selectedColor: AppColors.teal,
      disabledColor: AppColors.card,
      side: BorderSide(color: AppColors.tealBright.withValues(alpha: 0.25)),
      labelStyle: const TextStyle(
        color: AppColors.textPrimary,
        fontWeight: FontWeight.w600,
      ),
      secondaryLabelStyle: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w700,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      showCheckmark: false,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.backgroundRaised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w800,
        color: scheme.onSurface,
      ),
      contentTextStyle: base.textTheme.bodyMedium?.copyWith(
        color: AppColors.textMuted,
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.backgroundRaised,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: AppColors.backgroundRaised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      showDragHandle: true,
      dragHandleColor: AppColors.textMuted,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFF123D2E),
      contentTextStyle: const TextStyle(color: AppColors.textPrimary),
      actionTextColor: AppColors.gold,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dividerTheme: DividerThemeData(
      color: AppColors.tealBright.withValues(alpha: 0.14),
      thickness: 1,
      space: 1,
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      iconColor: AppColors.tealBright,
      textColor: AppColors.textPrimary,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.gold,
      linearTrackColor: Color(0xFF123D2E),
      circularTrackColor: Color(0xFF123D2E),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? const Color(0xFF231600)
            : AppColors.textMuted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? AppColors.gold
            : AppColors.card,
      ),
      trackOutlineColor: WidgetStateProperty.all(AppColors.cardBorder),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? AppColors.gold
            : Colors.transparent,
      ),
      checkColor: WidgetStateProperty.all(const Color(0xFF231600)),
      side: const BorderSide(color: AppColors.textMuted, width: 1.4),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? AppColors.gold
            : AppColors.textMuted,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: AppColors.backgroundRaised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      textStyle: const TextStyle(color: AppColors.textPrimary),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      textStyle: const TextStyle(color: AppColors.textPrimary),
      menuStyle: MenuStyle(
        backgroundColor: WidgetStateProperty.all(AppColors.backgroundRaised),
        surfaceTintColor: WidgetStateProperty.all(Colors.transparent),
        shape: WidgetStateProperty.all(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: const Color(0xFF123D2E),
        borderRadius: BorderRadius.circular(10),
      ),
      textStyle: const TextStyle(color: AppColors.textPrimary, fontSize: 12),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? AppColors.teal
              : AppColors.card,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.white
              : AppColors.textMuted,
        ),
        side: WidgetStateProperty.all(
          BorderSide(color: AppColors.tealBright.withValues(alpha: 0.25)),
        ),
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: AppColors.backgroundRaised,
      surfaceTintColor: Colors.transparent,
      headerBackgroundColor: AppColors.tealDark,
      headerForegroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor: AppColors.backgroundRaised,
      hourMinuteColor: AppColors.card,
      dayPeriodColor: AppColors.tealDark,
      dialBackgroundColor: AppColors.card,
      dialHandColor: AppColors.gold,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
  );
}
