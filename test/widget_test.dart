import 'package:flutter_test/flutter_test.dart';
import 'package:localbudget/main.dart';

void main() {
  testWidgets('app loads with offline budget title', (WidgetTester tester) async {
    await tester.pumpWidget(const BudgetApp());

    expect(find.text('Local Budget'), findsOneWidget);
  });
}
