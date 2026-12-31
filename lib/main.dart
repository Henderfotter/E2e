import 'package:flutter/material.dart';
import 'app.dart';
import 'security/signal_identity_vault.dart';

final signalIdentityVault = SignalIdentityVault();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await signalIdentityVault.initialize();
  runApp(const GostApp());
}
