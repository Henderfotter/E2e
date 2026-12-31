import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gost/app.dart';
import 'package:gost/security/signal_prekey_manager.dart';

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

  test('pre-key IDs are positive, ordered and unique', () {
    final ids = SignalPreKeyManager.nextPreKeyIds(startId: 7, count: 100);
    expect(ids.length, 100);
    expect(ids.first, 7);
    expect(ids.last, 106);
    expect(ids.toSet().length, 100);
  });

  test('pre-key ID range rejects invalid and overflowing values', () {
    expect(
      () => SignalPreKeyManager.nextPreKeyIds(startId: 0),
      throwsArgumentError,
    );
    expect(
      () => SignalPreKeyManager.nextPreKeyIds(startId: 0x7fffffff, count: 2),
      throwsArgumentError,
    );
  });
}
