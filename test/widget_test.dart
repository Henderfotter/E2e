import 'package:flutter_test/flutter_test.dart';
import 'package:gost/app.dart';

void main() {
  testWidgets('Gost explains setup when deployment configuration is absent', (tester) async {
    await tester.pumpWidget(const GostApp(isConfigured: false));
    await tester.pumpAndSettle();
    expect(find.text('Gost'), findsOneWidget);
    expect(find.textContaining('SUPABASE_URL'), findsOneWidget);
    expect(find.textContaining('SUPABASE_PUBLISHABLE_KEY'), findsOneWidget);
    expect(find.textContaining('GOST_RELAY_URL'), findsOneWidget);
  });
}
