import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

class GostAccountResult {
  const GostAccountResult({required this.publicId, this.recoveryKey, this.tokenHash});

  final String publicId;
  final String? recoveryKey;
  final String? tokenHash;
}

class GostAccountService {
  GostAccountService(this._client);

  final SupabaseClient _client;

  Future<GostAccountResult> register(String pin) async {
    final recoveryKey = _newRecoveryKey();
    final data = await _invoke({
      'action': 'register',
      'pin': pin,
      'recovery_key': recoveryKey,
    });
    final publicId = _string(data['public_id']);
    final tokenHash = _string(data['token_hash']);
    return GostAccountResult(
      publicId: publicId,
      tokenHash: tokenHash,
      recoveryKey: _string(data['recovery_key']).isEmpty
          ? recoveryKey
          : _string(data['recovery_key']),
    );
  }

  Future<GostAccountResult> login({
    required String publicId,
    required String pin,
  }) async {
    final data = await _invoke({
      'action': 'login',
      'public_id': publicId.trim().toUpperCase(),
      'pin': pin,
    });
    await establishSession(_string(data['token_hash']));
    return GostAccountResult(publicId: _string(data['public_id']));
  }

  Future<Map<String, dynamic>> _invoke(Map<String, dynamic> body) async {
    try {
      final response = await _client.functions.invoke(
        'gost-accounts',
        body: body,
      );
      final data = response.data;
      if (data is Map<String, dynamic>) return data;
      if (data is Map) return Map<String, dynamic>.from(data);
      throw const GostAccountException(
        'Servern svarade med ett oväntat format.',
      );
    } on FunctionException catch (error) {
      final details = error.details;
      if (details is Map && details['error'] is String) {
        throw GostAccountException(details['error'] as String);
      }
      throw const GostAccountException(
        'Kunde inte nå kontotjänsten. Försök igen.',
      );
    } on GostAccountException {
      rethrow;
    } catch (_) {
      throw const GostAccountException(
        'Något gick fel. Kontrollera anslutningen och försök igen.',
      );
    }
  }

  Future<void> establishSession(String tokenHash) async {
    if (tokenHash.isEmpty) {
      throw const GostAccountException(
        'Servern skapade ingen inloggningssession.',
      );
    }
    try {
      await _client.auth.verifyOTP(
        tokenHash: tokenHash,
        type: OtpType.magiclink,
      );
    } catch (_) {
      throw const GostAccountException(
        'Kontot skapades, men inloggningen kunde inte slutföras. Försök logga in.',
      );
    }
  }

  String _newRecoveryKey() {
    final random = Random.secure();
    return List<int>.generate(32, (_) => random.nextInt(256))
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  String _string(Object? value) => value is String ? value : '';
}

class GostAccountException implements Exception {
  const GostAccountException(this.message);
  final String message;

  @override
  String toString() => message;
}
