import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gost/app.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Gost starts and shows the chat home screen', (tester) async {
    await tester.pumpWidget(const GostApp());
    await tester.pumpAndSettle();
    expect(find.text('Gost'), findsOneWidget);
    expect(find.text('PRIVATA SAMTAL'), findsOneWidget);
  });
}
