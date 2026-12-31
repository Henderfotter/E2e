import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

class SafetyRecoveryKey {
  SafetyRecoveryKey._();

  static Uint8List generateBytes() {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(32, (_) => random.nextInt(256)),
    );
  }

  static String encode(Uint8List bytes) {
    if (bytes.length != 32) throw ArgumentError('Safety Recovery Key must be 256 bits.');
    return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  static Uint8List decode(String value) {
    final normalized = value.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(normalized)) {
      throw const FormatException('Invalid Safety Recovery Key.');
    }
    return Uint8List.fromList(List<int>.generate(
      32,
      (index) => int.parse(
        normalized.substring(index * 2, index * 2 + 2),
        radix: 16,
      ),
    ));
  }
}

/// Versioned client-side AEAD backup. The service receives only [toJson]
/// ciphertext and cannot decrypt it without the user's separate recovery key.
class SafetyRecoveryBackup {
  SafetyRecoveryBackup._();

  static const int version = 1;
  static const int maxPayloadBytes = 2 * 1024 * 1024;

  static final Hkdf _kdf = Hkdf(
    hmac: Hmac.sha256(),
    outputLength: 32,
  );
  static final AesGcm _aead = AesGcm.with256bits();

  static Future<Map<String, Object>> encrypt({
    required Uint8List recoveryKey,
    required String accountId,
    required int generation,
    required Map<String, String> profileRecords,
  }) async {
    if (recoveryKey.length != 32) {
      throw ArgumentError('Safety Recovery Key must be 256 bits.');
    }
    if (generation < 1 || accountId.isEmpty) {
      throw ArgumentError('Invalid account binding or backup generation.');
    }

    final clear = Uint8List.fromList(utf8.encode(jsonEncode({
      'version': version,
      'account_id': accountId,
      'generation': generation,
      'profile_records': profileRecords,
    })));
    if (clear.length > maxPayloadBytes) {
      clear.fillRange(0, clear.length, 0);
      throw ArgumentError('Recovery backup is too large.');
    }

    final salt = Uint8List.fromList(_randomBytes(16));
    final nonce = _aead.newNonce();
    final info = utf8.encode('gost/safety-recovery/v1/$accountId');
    final aad = utf8.encode('gost/safety-recovery/v1/$accountId/$generation');
    Uint8List? derivedBytes;
    try {
      final derived = await _kdf.deriveKey(
        secretKey: SecretKey(recoveryKey),
        nonce: salt,
        info: info,
      );
      derivedBytes = Uint8List.fromList(await derived.extractBytes());
      final box = await _aead.encrypt(
        clear,
        secretKey: SecretKey(derivedBytes),
        nonce: nonce,
        aad: aad,
      );
      return <String, Object>{
        'version': version,
        'account_id': accountId,
        'generation': generation,
        'salt': base64Encode(salt),
        'nonce': base64Encode(box.nonce),
        'ciphertext': base64Encode(box.cipherText),
        'tag': base64Encode(box.mac.bytes),
      };
    } finally {
      clear.fillRange(0, clear.length, 0);
      salt.fillRange(0, salt.length, 0);
      derivedBytes?.fillRange(0, derivedBytes.length, 0);
    }
  }

  static Future<Map<String, String>> decrypt({
    required Uint8List recoveryKey,
    required String expectedAccountId,
    required Map<String, dynamic> envelope,
  }) async {
    if (recoveryKey.length != 32) {
      throw ArgumentError('Safety Recovery Key must be 256 bits.');
    }
    final keys = envelope.keys.toList()..sort();
    if (keys.join(',') !=
        'account_id,ciphertext,generation,nonce,salt,tag,version') {
      throw const FormatException('Recovery backup envelope has unexpected fields.');
    }
    final v = envelope['version'];
    final accountId = envelope['account_id'];
    final generation = envelope['generation'];
    if (v != version ||
        accountId != expectedAccountId ||
        generation is! int ||
        generation < 1 ||
        envelope['salt'] is! String ||
        envelope['nonce'] is! String ||
        envelope['ciphertext'] is! String ||
        envelope['tag'] is! String) {
      throw const FormatException('Recovery backup is invalid or belongs to another account.');
    }

    final salt = Uint8List.fromList(base64Decode(envelope['salt'] as String));
    final nonce = Uint8List.fromList(base64Decode(envelope['nonce'] as String));
    final cipherText = Uint8List.fromList(base64Decode(envelope['ciphertext'] as String));
    final tag = Uint8List.fromList(base64Decode(envelope['tag'] as String));
    if (salt.length != 16 || nonce.length != 12 || tag.length != 16 ||
        cipherText.length > maxPayloadBytes) {
      throw const FormatException('Recovery backup envelope has invalid lengths.');
    }

    final info = utf8.encode('gost/safety-recovery/v1/$accountId');
    final aad = utf8.encode('gost/safety-recovery/v1/$accountId/$generation');
    Uint8List? derivedBytes;
    try {
      final derived = await _kdf.deriveKey(
        secretKey: SecretKey(recoveryKey),
        nonce: salt,
        info: info,
      );
      derivedBytes = Uint8List.fromList(await derived.extractBytes());
      final clear = await _aead.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(tag)),
        secretKey: SecretKey(derivedBytes),
        aad: aad,
      );
      try {
        final decoded = jsonDecode(utf8.decode(clear));
        if (decoded is! Map ||
            decoded['version'] != version ||
            decoded['account_id'] != expectedAccountId ||
            decoded['generation'] != generation ||
            decoded['profile_records'] is! Map) {
          throw const FormatException('Recovery backup contents do not match its envelope.');
        }
        return (decoded['profile_records'] as Map).map<String, String>(
          (key, value) => MapEntry(key as String, value as String),
        );
      } finally {
        clear.fillRange(0, clear.length, 0);
      }
    } finally {
      salt.fillRange(0, salt.length, 0);
      nonce.fillRange(0, nonce.length, 0);
      cipherText.fillRange(0, cipherText.length, 0);
      tag.fillRange(0, tag.length, 0);
      derivedBytes?.fillRange(0, derivedBytes.length, 0);
    }
  }

  static List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256));
  }
}
).hasMatch(normalized)) {
      throw const FormatException('Invalid Safety Recovery Key.');
    }
    return Uint8List.fromList(List<int>.generate(
      32,
      (index) => int.parse(normalized.substring(index * 2, index * 2 + 2), radix: 16),
    ));
  }
}

/// Versioned client-side AEAD backup. The service receives only [toJson]
/// ciphertext and cannot decrypt it without the user's separate recovery key.
class SafetyRecoveryBackup {
  SafetyRecoveryBackup._();

  static const int version = 1;
  static const int maxPayloadBytes = 2 * 1024 * 1024;

  static final Hkdf _kdf = Hkdf(
    hmac: Hmac.sha256(),
    outputLength: 32,
  );
  static final AesGcm _aead = AesGcm.with256bits();

  static Future<Map<String, Object>> encrypt({
    required Uint8List recoveryKey,
    required String accountId,
    required int generation,
    required Map<String, String> profileRecords,
  }) async {
    if (recoveryKey.length != 32) {
      throw ArgumentError('Safety Recovery Key must be 256 bits.');
    }
    if (generation < 1 || accountId.isEmpty) {
      throw ArgumentError('Invalid account binding or backup generation.');
    }

    final clear = Uint8List.fromList(utf8.encode(jsonEncode({
      'version': version,
      'account_id': accountId,
      'generation': generation,
      'profile_records': profileRecords,
    })));
    if (clear.length > maxPayloadBytes) {
      clear.fillRange(0, clear.length, 0);
      throw ArgumentError('Recovery backup is too large.');
    }

    final salt = Uint8List.fromList(_randomBytes(16));
    final nonce = _aead.newNonce();
    final info = utf8.encode('gost/safety-recovery/v1/$accountId');
    final aad = utf8.encode('gost/safety-recovery/v1/$accountId/$generation');
    Uint8List? derivedBytes;
    try {
      final derived = await _kdf.deriveKey(
        secretKey: SecretKey(recoveryKey),
        nonce: salt,
        info: info,
      );
      derivedBytes = Uint8List.fromList(await derived.extractBytes());
      final box = await _aead.encrypt(
        clear,
        secretKey: SecretKey(derivedBytes),
        nonce: nonce,
        aad: aad,
      );
      return <String, Object>{
        'version': version,
        'account_id': accountId,
        'generation': generation,
        'salt': base64Encode(salt),
        'nonce': base64Encode(box.nonce),
        'ciphertext': base64Encode(box.cipherText),
        'tag': base64Encode(box.mac.bytes),
      };
    } finally {
      clear.fillRange(0, clear.length, 0);
      salt.fillRange(0, salt.length, 0);
      derivedBytes?.fillRange(0, derivedBytes.length, 0);
    }
  }

  static Future<Map<String, String>> decrypt({
    required Uint8List recoveryKey,
    required String expectedAccountId,
    required Map<String, dynamic> envelope,
  }) async {
    if (recoveryKey.length != 32) {
      throw ArgumentError('Safety Recovery Key must be 256 bits.');
    }
    final keys = envelope.keys.toList()..sort();
    if (keys.join(',') !=
        'account_id,ciphertext,generation,nonce,salt,tag,version') {
      throw const FormatException('Recovery backup envelope has unexpected fields.');
    }
    final v = envelope['version'];
    final accountId = envelope['account_id'];
    final generation = envelope['generation'];
    if (v != version ||
        accountId != expectedAccountId ||
        generation is! int ||
        generation < 1 ||
        envelope['salt'] is! String ||
        envelope['nonce'] is! String ||
        envelope['ciphertext'] is! String ||
        envelope['tag'] is! String) {
      throw const FormatException('Recovery backup is invalid or belongs to another account.');
    }

    final salt = Uint8List.fromList(base64Decode(envelope['salt'] as String));
    final nonce = Uint8List.fromList(base64Decode(envelope['nonce'] as String));
    final cipherText = Uint8List.fromList(base64Decode(envelope['ciphertext'] as String));
    final tag = Uint8List.fromList(base64Decode(envelope['tag'] as String));
    if (salt.length != 16 || nonce.length != 12 || tag.length != 16 ||
        cipherText.length > maxPayloadBytes) {
      throw const FormatException('Recovery backup envelope has invalid lengths.');
    }

    final info = utf8.encode('gost/safety-recovery/v1/$accountId');
    final aad = utf8.encode('gost/safety-recovery/v1/$accountId/$generation');
    Uint8List? derivedBytes;
    try {
      final derived = await _kdf.deriveKey(
        secretKey: SecretKey(recoveryKey),
        nonce: salt,
        info: info,
      );
      derivedBytes = Uint8List.fromList(await derived.extractBytes());
      final clear = await _aead.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(tag)),
        secretKey: SecretKey(derivedBytes),
        aad: aad,
      );
      try {
        final decoded = jsonDecode(utf8.decode(clear));
        if (decoded is! Map ||
            decoded['version'] != version ||
            decoded['account_id'] != expectedAccountId ||
            decoded['generation'] != generation ||
            decoded['profile_records'] is! Map) {
          throw const FormatException('Recovery backup contents do not match its envelope.');
        }
        return (decoded['profile_records'] as Map).map<String, String>(
          (key, value) => MapEntry(key as String, value as String),
        );
      } finally {
        clear.fillRange(0, clear.length, 0);
      }
    } finally {
      salt.fillRange(0, salt.length, 0);
      nonce.fillRange(0, nonce.length, 0);
      cipherText.fillRange(0, cipherText.length, 0);
      tag.fillRange(0, tag.length, 0);
      derivedBytes?.fillRange(0, derivedBytes.length, 0);
    }
  }

  static List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256));
  }
}
).hasMatch(normalized)) {
      throw const FormatException('Invalid Safety Recovery Key.');
    }
    return Uint8List.fromList(List<int>.generate(
      32,
      (index) => int.parse(normalized.substring(index * 2, index * 2 + 2), radix: 16),
    ));
  }
}

/// Versioned client-side AEAD backup. The service receives only [toJson]
/// ciphertext and cannot decrypt it without the user's separate recovery key.
class SafetyRecoveryBackup {
  SafetyRecoveryBackup._();

  static const int version = 1;
  static const int maxPayloadBytes = 2 * 1024 * 1024;

  static final Hkdf _kdf = Hkdf(
    hmac: Hmac.sha256(),
    outputLength: 32,
  );
  static final AesGcm _aead = AesGcm.with256bits();

  static Future<Map<String, Object>> encrypt({
    required Uint8List recoveryKey,
    required String accountId,
    required int generation,
    required Map<String, String> profileRecords,
  }) async {
    if (recoveryKey.length != 32) {
      throw ArgumentError('Safety Recovery Key must be 256 bits.');
    }
    if (generation < 1 || accountId.isEmpty) {
      throw ArgumentError('Invalid account binding or backup generation.');
    }

    final clear = Uint8List.fromList(utf8.encode(jsonEncode({
      'version': version,
      'account_id': accountId,
      'generation': generation,
      'profile_records': profileRecords,
    })));
    if (clear.length > maxPayloadBytes) {
      clear.fillRange(0, clear.length, 0);
      throw ArgumentError('Recovery backup is too large.');
    }

    final salt = Uint8List.fromList(_randomBytes(16));
    final nonce = _aead.newNonce();
    final info = utf8.encode('gost/safety-recovery/v1/$accountId');
    final aad = utf8.encode('gost/safety-recovery/v1/$accountId/$generation');
    Uint8List? derivedBytes;
    try {
      final derived = await _kdf.deriveKey(
        secretKey: SecretKey(recoveryKey),
        nonce: salt,
        info: info,
      );
      derivedBytes = Uint8List.fromList(await derived.extractBytes());
      final box = await _aead.encrypt(
        clear,
        secretKey: SecretKey(derivedBytes),
        nonce: nonce,
        aad: aad,
      );
      return <String, Object>{
        'version': version,
        'account_id': accountId,
        'generation': generation,
        'salt': base64Encode(salt),
        'nonce': base64Encode(box.nonce),
        'ciphertext': base64Encode(box.cipherText),
        'tag': base64Encode(box.mac.bytes),
      };
    } finally {
      clear.fillRange(0, clear.length, 0);
      salt.fillRange(0, salt.length, 0);
      derivedBytes?.fillRange(0, derivedBytes.length, 0);
    }
  }

  static Future<Map<String, String>> decrypt({
    required Uint8List recoveryKey,
    required String expectedAccountId,
    required Map<String, dynamic> envelope,
  }) async {
    if (recoveryKey.length != 32) {
      throw ArgumentError('Safety Recovery Key must be 256 bits.');
    }
    final keys = envelope.keys.toList()..sort();
    if (keys.join(',') !=
        'account_id,ciphertext,generation,nonce,salt,tag,version') {
      throw const FormatException('Recovery backup envelope has unexpected fields.');
    }
    final v = envelope['version'];
    final accountId = envelope['account_id'];
    final generation = envelope['generation'];
    if (v != version ||
        accountId != expectedAccountId ||
        generation is! int ||
        generation < 1 ||
        envelope['salt'] is! String ||
        envelope['nonce'] is! String ||
        envelope['ciphertext'] is! String ||
        envelope['tag'] is! String) {
      throw const FormatException('Recovery backup is invalid or belongs to another account.');
    }

    final salt = Uint8List.fromList(base64Decode(envelope['salt'] as String));
    final nonce = Uint8List.fromList(base64Decode(envelope['nonce'] as String));
    final cipherText = Uint8List.fromList(base64Decode(envelope['ciphertext'] as String));
    final tag = Uint8List.fromList(base64Decode(envelope['tag'] as String));
    if (salt.length != 16 || nonce.length != 12 || tag.length != 16 ||
        cipherText.length > maxPayloadBytes) {
      throw const FormatException('Recovery backup envelope has invalid lengths.');
    }

    final info = utf8.encode('gost/safety-recovery/v1/$accountId');
    final aad = utf8.encode('gost/safety-recovery/v1/$accountId/$generation');
    Uint8List? derivedBytes;
    try {
      final derived = await _kdf.deriveKey(
        secretKey: SecretKey(recoveryKey),
        nonce: salt,
        info: info,
      );
      derivedBytes = Uint8List.fromList(await derived.extractBytes());
      final clear = await _aead.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(tag)),
        secretKey: SecretKey(derivedBytes),
        aad: aad,
      );
      try {
        final decoded = jsonDecode(utf8.decode(clear));
        if (decoded is! Map ||
            decoded['version'] != version ||
            decoded['account_id'] != expectedAccountId ||
            decoded['generation'] != generation ||
            decoded['profile_records'] is! Map) {
          throw const FormatException('Recovery backup contents do not match its envelope.');
        }
        return (decoded['profile_records'] as Map).map<String, String>(
          (key, value) => MapEntry(key as String, value as String),
        );
      } finally {
        clear.fillRange(0, clear.length, 0);
      }
    } finally {
      salt.fillRange(0, salt.length, 0);
      nonce.fillRange(0, nonce.length, 0);
      cipherText.fillRange(0, cipherText.length, 0);
      tag.fillRange(0, tag.length, 0);
      derivedBytes?.fillRange(0, derivedBytes.length, 0);
    }
  }

  static List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256));
  }
}
).hasMatch(normalized)) {
      throw const FormatException('Invalid Safety Recovery Key.');
    }
    return Uint8List.fromList(List<int>.generate(
      32,
      (index) => int.parse(normalized.substring(index * 2, index * 2 + 2), radix: 16),
    ));
  }
}

/// Versioned client-side AEAD backup. The service receives only [toJson]
/// ciphertext and cannot decrypt it without the user's separate recovery key.
class SafetyRecoveryBackup {
  SafetyRecoveryBackup._();

  static const int version = 1;
  static const int maxPayloadBytes = 2 * 1024 * 1024;

  static final Hkdf _kdf = Hkdf(
    hmac: Hmac.sha256(),
    outputLength: 32,
  );
  static final AesGcm _aead = AesGcm.with256bits();

  static Future<Map<String, Object>> encrypt({
    required Uint8List recoveryKey,
    required String accountId,
    required int generation,
    required Map<String, String> profileRecords,
  }) async {
    if (recoveryKey.length != 32) {
      throw ArgumentError('Safety Recovery Key must be 256 bits.');
    }
    if (generation < 1 || accountId.isEmpty) {
      throw ArgumentError('Invalid account binding or backup generation.');
    }

    final clear = Uint8List.fromList(utf8.encode(jsonEncode({
      'version': version,
      'account_id': accountId,
      'generation': generation,
      'profile_records': profileRecords,
    })));
    if (clear.length > maxPayloadBytes) {
      clear.fillRange(0, clear.length, 0);
      throw ArgumentError('Recovery backup is too large.');
    }

    final salt = Uint8List.fromList(_randomBytes(16));
    final nonce = _aead.newNonce();
    final info = utf8.encode('gost/safety-recovery/v1/$accountId');
    final aad = utf8.encode('gost/safety-recovery/v1/$accountId/$generation');
    Uint8List? derivedBytes;
    try {
      final derived = await _kdf.deriveKey(
        secretKey: SecretKey(recoveryKey),
        nonce: salt,
        info: info,
      );
      derivedBytes = Uint8List.fromList(await derived.extractBytes());
      final box = await _aead.encrypt(
        clear,
        secretKey: SecretKey(derivedBytes),
        nonce: nonce,
        aad: aad,
      );
      return <String, Object>{
        'version': version,
        'account_id': accountId,
        'generation': generation,
        'salt': base64Encode(salt),
        'nonce': base64Encode(box.nonce),
        'ciphertext': base64Encode(box.cipherText),
        'tag': base64Encode(box.mac.bytes),
      };
    } finally {
      clear.fillRange(0, clear.length, 0);
      salt.fillRange(0, salt.length, 0);
      derivedBytes?.fillRange(0, derivedBytes.length, 0);
    }
  }

  static Future<Map<String, String>> decrypt({
    required Uint8List recoveryKey,
    required String expectedAccountId,
    required Map<String, dynamic> envelope,
  }) async {
    if (recoveryKey.length != 32) {
      throw ArgumentError('Safety Recovery Key must be 256 bits.');
    }
    final keys = envelope.keys.toList()..sort();
    if (keys.join(',') !=
        'account_id,ciphertext,generation,nonce,salt,tag,version') {
      throw const FormatException('Recovery backup envelope has unexpected fields.');
    }
    final v = envelope['version'];
    final accountId = envelope['account_id'];
    final generation = envelope['generation'];
    if (v != version ||
        accountId != expectedAccountId ||
        generation is! int ||
        generation < 1 ||
        envelope['salt'] is! String ||
        envelope['nonce'] is! String ||
        envelope['ciphertext'] is! String ||
        envelope['tag'] is! String) {
      throw const FormatException('Recovery backup is invalid or belongs to another account.');
    }

    final salt = Uint8List.fromList(base64Decode(envelope['salt'] as String));
    final nonce = Uint8List.fromList(base64Decode(envelope['nonce'] as String));
    final cipherText = Uint8List.fromList(base64Decode(envelope['ciphertext'] as String));
    final tag = Uint8List.fromList(base64Decode(envelope['tag'] as String));
    if (salt.length != 16 || nonce.length != 12 || tag.length != 16 ||
        cipherText.length > maxPayloadBytes) {
      throw const FormatException('Recovery backup envelope has invalid lengths.');
    }

    final info = utf8.encode('gost/safety-recovery/v1/$accountId');
    final aad = utf8.encode('gost/safety-recovery/v1/$accountId/$generation');
    Uint8List? derivedBytes;
    try {
      final derived = await _kdf.deriveKey(
        secretKey: SecretKey(recoveryKey),
        nonce: salt,
        info: info,
      );
      derivedBytes = Uint8List.fromList(await derived.extractBytes());
      final clear = await _aead.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(tag)),
        secretKey: SecretKey(derivedBytes),
        aad: aad,
      );
      try {
        final decoded = jsonDecode(utf8.decode(clear));
        if (decoded is! Map ||
            decoded['version'] != version ||
            decoded['account_id'] != expectedAccountId ||
            decoded['generation'] != generation ||
            decoded['profile_records'] is! Map) {
          throw const FormatException('Recovery backup contents do not match its envelope.');
        }
        return (decoded['profile_records'] as Map).map<String, String>(
          (key, value) => MapEntry(key as String, value as String),
        );
      } finally {
        clear.fillRange(0, clear.length, 0);
      }
    } finally {
      salt.fillRange(0, salt.length, 0);
      nonce.fillRange(0, nonce.length, 0);
      cipherText.fillRange(0, cipherText.length, 0);
      tag.fillRange(0, tag.length, 0);
      derivedBytes?.fillRange(0, derivedBytes.length, 0);
    }
  }

  static List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256));
  }
}
