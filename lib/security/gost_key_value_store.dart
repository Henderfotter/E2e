import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract interface class GostKeyValueStore {
  Future<String?> read({required String key});
  Future<void> write({required String key, required String value});
  Future<void> delete({required String key});
  Future<bool> containsKey({required String key});
  Future<Map<String, String>> readAll();
  Future<void> replaceAll(Map<String, String> values);
  Future<void> close();
  void dispose();
}

/// A store that can atomically commit all writes made during one callback.
abstract interface class TransactionalGostKeyValueStore
    implements GostKeyValueStore {
  Future<T> transaction<T>(Future<T> Function() action);
}

/// Runs a security-sensitive Signal state transition atomically or fails closed.
Future<T> runGostTransaction<T>(
  GostKeyValueStore store,
  Future<T> Function() action,
) {
  if (store is! TransactionalGostKeyValueStore) {
    throw StateError('Signal storage does not support atomic transactions.');
  }
  return store.transaction(action);
}

class FlutterGostKeyValueStore implements GostKeyValueStore {
  FlutterGostKeyValueStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read({required String key}) => _storage.read(key: key);

  @override
  Future<void> write({required String key, required String value}) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete({required String key}) => _storage.delete(key: key);

  @override
  Future<bool> containsKey({required String key}) =>
      _storage.containsKey(key: key);

  @override
  Future<Map<String, String>> readAll() => _storage.readAll();

  @override
  Future<void> replaceAll(Map<String, String> values) async {
    await _storage.deleteAll();
    for (final entry in values.entries) {
      await _storage.write(key: entry.key, value: entry.value);
    }
  }

  @override
  Future<void> close() async => dispose();

  @override
  void dispose() {}
}

/// One encrypted key-value namespace per duress-vault profile. Platform
/// storage contains one neutral container key; opaque Session.blobName values
/// are used only inside that encrypted container. All records live in an
/// authenticated AES-GCM envelope derived from the active profile's blob key.
class ProfileScopedSecureStorage implements TransactionalGostKeyValueStore {
  ProfileScopedSecureStorage({
    required Uint8List blobKey,
    required this.blobName,
    FlutterSecureStorage? storage,
  })  : _key = Uint8List.fromList(blobKey),
        _storage = storage ?? const FlutterSecureStorage();

  static const _aad = 'gost/profile-store/v1';
  static const _version = 1;
  static const storageContainerKey = 'gost.profile.data.v1';

  final Uint8List _key;
  final String blobName;
  final FlutterSecureStorage _storage;
  final AesGcm _aead = AesGcm.with256bits();

  static final Map<String, Future<void>> _globalTails = {};
  Future<void> _tail = Future<void>.value();
  bool _disposed = false;
  Map<String, String>? _transactionValues;
  static final Object _transactionZoneKey = Object();

  Future<T> _locked<T>(Future<T> Function() work) {
    if (identical(Zone.current[_transactionZoneKey], this)) return work();
    final previous = _globalTails[storageContainerKey] ?? Future<void>.value();
    final done = Completer<void>();
    _globalTails[storageContainerKey] = done.future;
    _tail = done.future;
    return () async {
      await previous;
      try {
        if (_disposed) throw StateError('Profile storage is locked.');
        return await work();
      } finally {
        done.complete();
        if (identical(_globalTails[storageContainerKey], done.future)) {
          _globalTails.remove(storageContainerKey);
        }
      }
    }();
  }

  Future<Map<String, String>> _loadUnlocked() async {
    if (identical(Zone.current[_transactionZoneKey], this)) {
      return Map<String, String>.from(_transactionValues!);
    }
    final containerRaw = await _storage.read(key: storageContainerKey);
    if (containerRaw == null) return <String, String>{};
    final container = jsonDecode(containerRaw);
    if (container is! Map) {
      throw StateError('Profile storage container is invalid.');
    }
    final raw = container[blobName];
    if (raw == null) return <String, String>{};
    if (raw is! String) throw StateError('Profile storage envelope is invalid.');
    final envelope = jsonDecode(raw);
    if (envelope is! Map ||
        envelope['v'] != _version ||
        envelope['n'] is! String ||
        envelope['c'] is! String ||
        envelope['m'] is! String) {
      throw StateError('Profile storage envelope is invalid.');
    }
    final nonce = base64Decode(envelope['n'] as String);
    final cipherText = base64Decode(envelope['c'] as String);
    final mac = Mac(base64Decode(envelope['m'] as String));
    final clear = await _aead.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: mac),
      secretKey: SecretKey(_key),
      aad: utf8.encode(_aad),
    );
    try {
      final decoded = jsonDecode(utf8.decode(clear));
      if (decoded is! Map) {
        throw StateError('Profile storage contents are invalid.');
      }
      return decoded.map<String, String>(
        (key, value) => MapEntry(key as String, value as String),
      );
    } finally {
      clear.fillRange(0, clear.length, 0);
    }
  }

  Future<void> _saveUnlocked(Map<String, String> values) async {
    if (identical(Zone.current[_transactionZoneKey], this)) {
      _transactionValues = Map<String, String>.from(values);
      return;
    }
    final clear = Uint8List.fromList(utf8.encode(jsonEncode(values)));
    try {
      final nonce = _aead.newNonce();
      final box = await _aead.encrypt(
        clear,
        secretKey: SecretKey(_key),
        nonce: nonce,
        aad: utf8.encode(_aad),
      );
      final envelope = jsonEncode(<String, Object>{
        'v': _version,
        'n': base64Encode(box.nonce),
        'c': base64Encode(box.cipherText),
        'm': base64Encode(box.mac.bytes),
      });
      final containerRaw = await _storage.read(key: storageContainerKey);
      final container = containerRaw == null
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(jsonDecode(containerRaw) as Map);
      container[blobName] = envelope;
      final encodedContainer = jsonEncode(container);
      await _storage.write(key: storageContainerKey, value: encodedContainer);
      // Read-after-write catches a backend that did not persist the latest
      // complete envelope before the operation reports success.
      final persisted = await _storage.read(key: storageContainerKey);
      if (persisted != encodedContainer) {
        throw StateError('Profile storage did not persist the new envelope.');
      }
    } finally {
      clear.fillRange(0, clear.length, 0);
    }
  }

  @override
  Future<String?> read({required String key}) =>
      _locked(() async => (await _loadUnlocked())[key]);

  @override
  Future<void> write({required String key, required String value}) =>
      _locked(() async {
        final values = await _loadUnlocked();
        values[key] = value;
        await _saveUnlocked(values);
      });

  @override
  Future<void> delete({required String key}) =>
      _locked(() async {
        final values = await _loadUnlocked();
        values.remove(key);
        if (identical(Zone.current[_transactionZoneKey], this)) {
          await _saveUnlocked(values);
        } else if (values.isEmpty) {
          final containerRaw = await _storage.read(key: storageContainerKey);
          if (containerRaw != null) {
            final container = Map<String, dynamic>.from(
              jsonDecode(containerRaw) as Map,
            );
            container.remove(blobName);
            if (container.isEmpty) {
              await _storage.delete(key: storageContainerKey);
            } else {
              await _storage.write(
                key: storageContainerKey,
                value: jsonEncode(container),
              );
            }
          }
        } else {
          await _saveUnlocked(values);
        }
      });

  @override
  Future<bool> containsKey({required String key}) =>
      _locked(() async => (await _loadUnlocked()).containsKey(key));

  @override
  Future<Map<String, String>> readAll() =>
      _locked(_loadUnlocked);

  @override
  Future<void> replaceAll(Map<String, String> values) =>
      _locked(() => _saveUnlocked(Map<String, String>.from(values)));

  /// Removes the legacy encrypted profile envelope only after SQLCipher
  /// migration has been committed, reopened and integrity-checked.
  Future<void> retireLegacyProfileData() => _locked(() async {
        final raw = await _storage.read(key: storageContainerKey);
        if (raw == null) return;
        final decoded = jsonDecode(raw);
        if (decoded is! Map) {
          throw StateError('Legacy profile container is invalid.');
        }
        final container = Map<String, dynamic>.from(decoded);
        if (!container.containsKey(blobName)) return;
        container.remove(blobName);
        if (container.isEmpty) {
          await _storage.delete(key: storageContainerKey);
        } else {
          final encoded = jsonEncode(container);
          await _storage.write(key: storageContainerKey, value: encoded);
          if (await _storage.read(key: storageContainerKey) != encoded) {
            throw StateError('Legacy profile retirement was not persisted.');
          }
        }
      });

  /// Buffers all key/value mutations and persists one authenticated envelope.
  /// If the callback throws, the staged map is discarded without a write.
  @override
  Future<T> transaction<T>(Future<T> Function() action) {
    if (identical(Zone.current[_transactionZoneKey], this)) return action();
    return _locked(() async {
      _transactionValues = await _loadUnlocked();
      try {
        final result = await runZoned(
          action,
          zoneValues: <Object, Object>{_transactionZoneKey: this},
        );
        final committed = Map<String, String>.from(_transactionValues!);
        _transactionValues = null;
        await _saveUnlocked(committed);
        return result;
      } finally {
        _transactionValues = null;
      }
    });
  }

  @override
  Future<void> close() async {
    _disposed = true;
    // Do not mutate key bytes while an in-flight AEAD operation is using them.
    await _tail;
    _key.fillRange(0, _key.length, 0);
  }

  @override
  void dispose() {
    if (_disposed) return;
    unawaited(close());
  }
}
