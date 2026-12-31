import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app.dart';
import 'security/gost_runtime.dart';

const _supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const _supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await GostRuntime.instance.initialize();
  final configured = _supabaseUrl.isNotEmpty &&
      _supabaseAnonKey.isNotEmpty &&
      GostRuntime.relayUrl.isNotEmpty;
  if (configured) {
    await Supabase.initialize(url: _supabaseUrl, anonKey: _supabaseAnonKey);
  }
  runApp(GostApp(isConfigured: configured));
}
