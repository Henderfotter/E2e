import 'package:flutter/material.dart';
import 'app.dart';
import 'security/signal_identity_vault.dart';
import 'security/signal_prekey_manager.dart';

final signalIdentityVault = SignalIdentityVault();
final signalPreKeyManager = SignalPreKeyManager();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await signalIdentityVault.initialize();
  await signalPreKeyManager.initialize(identityVault: signalIdentityVault);
  runApp(const GostApp());
}
