import 'package:material_ui/material_ui.dart';

import 'security/duress/duress_bootstrap_gate.dart';
import 'theme/gost_theme.dart';

class GostApp extends StatelessWidget {
  const GostApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Gost',
    debugShowCheckedModeBanner: false,
    theme: GostTheme.dark,
    home: const DuressBootstrapGate(),
  );
}
