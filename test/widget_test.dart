import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gost/app.dart';

void main() {
  testWidgets('Gost root application builds', (tester) async {
    await tester.pumpWidget(const GostApp());

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.byType(GostApp), findsOneWidget);
  });
}
