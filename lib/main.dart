import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app.dart';
import 'app_config.dart';

const _supabaseUrl = String.fromEnvironment(
  'SUPABASE_URL',
  defaultValue: GostAppConfig.supabaseUrl,
);
const _supabasePublishableKey = String.fromEnvironment(
  'SUPABASE_PUBLISHABLE_KEY',
  defaultValue: GostAppConfig.supabasePublishableKey,
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Supabase auth is needed for the current Gost-ID/PIN login screen.
  // Signal identity and prekeys are deliberately NOT initialized here:
  // they are initialized only after a real authenticated profile is selected.
  final configured = _supabaseUrl.isNotEmpty &&
      _supabasePublishableKey.isNotEmpty &&
      GostAppConfig.relayUrl.isNotEmpty;
  if (configured) {
    await Supabase.initialize(
      url: _supabaseUrl,
      publishableKey: _supabasePublishableKey,
    );
  }
  runApp(GostApp(isConfigured: configured));
}
