import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app.dart';
import 'security/gost_runtime.dart';

const _supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const _supabasePublishableKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await GostRuntime.instance.initialize();
  final configured = _supabaseUrl.isNotEmpty &&
      _supabasePublishableKey.isNotEmpty &&
      GostRuntime.relayUrl.isNotEmpty;
  if (configured) {
    await Supabase.initialize(url: _supabaseUrl, publishableKey: _supabasePublishableKey);
  }
  runApp(GostApp(isConfigured: configured));
}
