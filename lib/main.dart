import 'package:flutter/widgets.dart';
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

  // Do not initialize Signal identity/prekeys during process startup.
  // Account-specific cryptographic state is initialized only after the
  // authenticated real-profile bootstrap has been selected.
  final configured = _supabaseUrl.isNotEmpty &&
      _supabasePublishableKey.isNotEmpty &&
      GostAppConfig.relayUrl.isNotEmpty;

  runApp(GostApp(isConfigured: configured));
}
