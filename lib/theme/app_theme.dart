import 'package:material_ui/material_ui.dart';

import '../logic/fee_calculator.dart';

/// Semantic colours shared by the grid, badges and PDFs.
class AppColors {
  const AppColors._();

  static const Color paid = Color(0xFF2E7D32);
  static const Color partial = Color(0xFFEF6C00);
  static const Color due = Color(0xFFC62828);
  static const Color notEnrolled = Color(0xFF9E9E9E);

  /// Enrolled but not billable yet (postpaid: due from next month).
  static const Color upcoming = Color(0xFF1565C0);
  static const Color upcomingTint = Color(0xFFE3F2FD);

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
        return const Color(0xFFE8F5E9);
      case MonthStatus.partial:
        return const Color(0xFFFFF3E0);
      case MonthStatus.unpaid:
        return const Color(0xFFFFEBEE);
      case MonthStatus.notEnrolled:
        return const Color(0xFFF2F2F2);
    }
  }
}

ThemeData buildAppTheme() {
  const seed = Color(0xFF00695C);
  final scheme = ColorScheme.fromSeed(seedColor: seed);
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: scheme.outlineVariant),
  );

  return base.copyWith(
    scaffoldBackgroundColor: const Color(0xFFF6F7F7),
    appBarTheme: AppBarThemeData(
      backgroundColor: const Color(0xFFF6F7F7),
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 1,
      centerTitle: false,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        color: scheme.onSurface,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: Colors.white,
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: scheme.primary, width: 1.6),
      ),
      errorBorder: border.copyWith(
        borderSide: BorderSide(color: scheme.error, width: 1.2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: 0.6),
      thickness: 1,
      space: 1,
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 2),
    ),
  );
}
