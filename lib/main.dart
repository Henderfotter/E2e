import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'app_config.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Configure the hosted Supabase client before the auth gate or relay runtime
  // accesses Supabase.instance. The publishable key is safe for client use;
  // authorization is enforced by user sessions and server-side RLS/functions.
  await Supabase.initialize(
    url: GostAppConfig.supabaseUrl,
    publishableKey: GostAppConfig.supabasePublishableKey,
  );

  runApp(const GostApp());
}
