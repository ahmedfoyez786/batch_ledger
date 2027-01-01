import 'package:batch_ledger_web/theme/app_theme.dart';
import 'package:batch_ledger_web/widgets/app_widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('Option 3 theme is dark teal with gold primary actions', () {
    final theme = buildAppTheme();
    expect(theme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, AppColors.background);
    expect(theme.colorScheme.secondary, AppColors.gold);
    expect(
      theme.navigationBarTheme.backgroundColor,
      AppColors.backgroundRaised,
    );
  });

  testWidgets('status pills and due badge show PAID / DUE', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: const Scaffold(
          body: Column(
            children: [
              StatusPill(paid: true),
              StatusPill(paid: false),
              DueBadge(amount: 0, currency: 'BDT'),
              DueBadge(amount: 1500, currency: 'BDT'),
              GradientAvatar(name: 'Ariful Islam'),
            ],
          ),
        ),
      ),
    );

    expect(find.text('PAID'), findsNWidgets(2));
    expect(find.text('DUE'), findsOneWidget);
    expect(find.text('DUE 1,500'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);
  });
}
