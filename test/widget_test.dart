import 'package:flutter_test/flutter_test.dart';
import 'package:gost/app.dart';
void main() {
  testWidgets('Gost starts and shows the chat home screen', (tester) async {
    await tester.pumpWidget(const GostApp());
    expect(find.text('Gost'), findsOneWidget);
    expect(find.text('PRIVATA SAMTAL'), findsOneWidget);
  });
}
