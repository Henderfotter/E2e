import 'package:flutter/material.dart';
import 'package:libsignal/libsignal.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';

const _supabaseUrl = 'https://lavcwniizbklirztekph.supabase.co';
const _supabasePublishableKey = 'sb_publishable_AjpnlD2_9BufM6BzBHfJZw_4NV9R4AV';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LibSignal.init();
  await Supabase.initialize(
    url: _supabaseUrl,
    publishableKey: _supabasePublishableKey,
  );
  runApp(const GostApp());
}
