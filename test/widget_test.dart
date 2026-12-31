import 'package:flutter_test/flutter_test.dart';
import 'package:gost/app.dart';

void main() {
  testWidgets('Gost starts and shows the private chat home screen', (tester) async {
    await tester.pumpWidget(const GostApp());
    await tester.pumpAndSettle();

    expect(find.text('Gost'), findsOneWidget);
    expect(find.text('PRIVATA SAMTAL'), findsOneWidget);
    expect(find.text('Alex'), findsOneWidget);
  });
}
