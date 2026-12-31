import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Platform boundary for the upstream duress-vault device secret.
///
/// Android stores the root key in Android Keystore and returns only an HMAC
/// derived 32-byte device secret. A missing key for an existing vault is a
/// hard failure: never replace it with a new key.
class DuressDeviceSecret {
  DuressDeviceSecret._();

  static const MethodChannel _channel = MethodChannel('duress/device');

  static Future<String> vaultPath() async {
    final path = await _channel.invokeMethod<String>('vaultPath');
    if (path == null || path.isEmpty) {
      throw StateError('The protected vault path is unavailable.');
    }
    return path;
  }

  static Future<Uint8List> read(String path) async {
    final bytes = await _channel.invokeMethod<Uint8List>(
      'deviceSecret',
      <String, Object>{'path': path},
    );
    if (bytes == null || bytes.length != 32) {
      throw StateError('The device-bound secret is unavailable.');
    }
    return Uint8List.fromList(bytes);
  }

  /// Must only be called after Vault.delete() succeeded and the vault file
  /// no longer exists. Never call this from the panic unlock path.
  static Future<void> deleteAfterVaultReset(String path) async {
    await _channel.invokeMethod<void>(
      'deleteDeviceSecret',
      <String, Object>{'path': path},
    );
  }
}
