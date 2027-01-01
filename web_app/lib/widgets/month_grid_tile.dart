import 'package:material_ui/material_ui.dart';

import '../logic/fee_calculator.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

/// One cell of the 12-month ledger.
class MonthGridTile extends StatelessWidget {
  const MonthGridTile({super.key, required this.ledger, this.onTap});

  final MonthLedger ledger;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final upcoming = ledger.isUpcoming;
    final color = upcoming
        ? AppColors.upcoming
        : AppColors.forStatus(ledger.status);
    final background = upcoming
        ? AppColors.upcomingTint
        : AppColors.tintForStatus(ledger.status);
    final enrolled = ledger.isEnrolled;

    return Semantics(
      label: _semanticsLabel(),
      button: enrolled,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: enrolled ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  shortMonth(ledger.month).toUpperCase(),
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 0.4,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _amountLabel(),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: color,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _caption(),
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w600,
                    color: color.withValues(alpha: 0.9),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _amountLabel() {
    switch (ledger.status) {
      case MonthStatus.notEnrolled:
        return '—';
      case MonthStatus.paid:
        return amountText(ledger.fee);
      case MonthStatus.partial:
      case MonthStatus.unpaid:
        return amountText(ledger.due);
    }
  }

  String _caption() {
    switch (ledger.status) {
      case MonthStatus.notEnrolled:
        return 'n/a';
      case MonthStatus.paid:
        return 'paid';
      case MonthStatus.partial:
        return 'part';
      case MonthStatus.unpaid:
        return ledger.billed ? 'due' : 'upcoming';
    }
  }

  String _semanticsLabel() {
    final month = monthName(ledger.month);
    switch (ledger.status) {
      case MonthStatus.notEnrolled:
        return '$month, not enrolled';
      case MonthStatus.paid:
        return '$month, paid in full';
      case MonthStatus.partial:
        return '$month, partially paid, ${amountText(ledger.due)} due';
      case MonthStatus.unpaid:
        return ledger.billed
            ? '$month, unpaid, ${amountText(ledger.due)} due'
            : '$month, upcoming, ${amountText(ledger.due)} expected';
    }
  }
}
