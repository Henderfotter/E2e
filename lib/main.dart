import 'package:flutter/widgets.dart';

import 'app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Network services are intentionally not initialized here. The local
  // duress PIN gate decides whether the real account may start.
  runApp(const GostApp());
}
