import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app.dart';
import 'app_config.dart';
import 'security/gost_runtime.dart';

const _supabaseUrl = String.fromEnvironment('SUPABASE_URL', defaultValue: GostAppConfig.supabaseUrl);
const _supabasePublishableKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY', defaultValue: GostAppConfig.supabasePublishableKey);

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
