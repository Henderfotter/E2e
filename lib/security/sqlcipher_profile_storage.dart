import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart' hide PublicKey;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:libsignal/libsignal.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'gost_key_value_store.dart';

/// Per-profile SQLCipher database. A random 256-bit database key is wrapped
/// with the unlocked profile key and stored in Keystore-backed secure storage.
/// The PIN is never used as a database key.
class SqlCipherProfileStorage implements TransactionalGostKeyValueStore {
  SqlCipherProfileStorage({
    required Uint8List blobKey,
    required this.blobName,
    FlutterSecureStorage? storage,
  })  : _profileKey = Uint8List.fromList(blobKey),
        _secureStorage = storage ?? const FlutterSecureStorage();

  static const _keyContainerKey = 'gost.sqlcipher.keys.v1';
  static const _keyContainerVersion = 1;
  static const _schemaVersion = 1;
  static const _aadPrefix = 'gost/sqlcipher-db-key/v1/';
  static const _transactionZoneKey = Object();
  static const _deviceChannel = MethodChannel('duress/device');

  final Uint8List _profileKey;
  final String blobName;
  final FlutterSecureStorage _secureStorage;
  final AesGcm _aead = AesGcm.with256bits();

  static final Map<String, Future<void>> _tails = <String, Future<void>>{};
  static Future<void> _metadataTail = Future<void>.value();

  Future<void> _tail = Future<void>.value();
  Future<Database>? _databaseFuture;
  Future<void>? _closeFuture;
  bool _closed = false;

  Future<T> _withLock<T>(Future<T> Function() action) {
    final context = Zone.current[_transactionZoneKey];
    if (context is _SqlTransactionContext &&
        context.active &&
        identical(context.owner, this)) {
      return action();
    }
    final lockKey = 'sqlcipher/$blobName';
    final previous = _tails[lockKey] ?? Future<void>.value();
    final done = Completer<void>();
    _tails[lockKey] = done.future;
    _tail = done.future;
    return () async {
      await previous;
      try {
        if (_closed) throw StateError('Profile SQLCipher storage is closed.');
        return await action();
      } finally {
        done.complete();
        if (identical(_tails[lockKey], done.future)) _tails.remove(lockKey);
      }
    }();
  }

  static Future<T> _withMetadataLock<T>(Future<T> Function() action) async {
    final previous = _metadataTail;
    final done = Completer<void>();
    _metadataTail = done.future;
    await previous;
    try {
      return await action();
    } finally {
      done.complete();
    }
  }

  Future<Map<String, dynamic>> _readKeyContainer() async {
    final raw = await _secureStorage.read(key: _keyContainerKey);
    if (raw == null) {
      return <String, dynamic>{
        'version': _keyContainerVersion,
        'profiles': <String, dynamic>{},
      };
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map ||
        decoded['version'] != _keyContainerVersion ||
        decoded['profiles'] is! Map) {
      throw StateError('SQLCipher key metadata is invalid. Recovery is required.');
    }
    return <String, dynamic>{
      'version': _keyContainerVersion,
      'profiles': Map<String, dynamic>.from(decoded['profiles'] as Map),
    };
  }

  Future<void> _writeKeyContainer(Map<String, dynamic> container) async {
    final encoded = jsonEncode(container);
    await _secureStorage.write(key: _keyContainerKey, value: encoded);
    if (await _secureStorage.read(key: _keyContainerKey) != encoded) {
      throw StateError('SQLCipher key metadata was not persisted.');
    }
  }

  Future<String> _databasePath() async {
    final digest = await Sha256().hash(utf8.encode(blobName));
    final name = digest.bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    final path = await _deviceChannel.invokeMethod<String>(
      'signalDatabasePath',
      <String, Object>{'fileName': 'gost_profile_$name.db'},
    );
    if (path == null || path.isEmpty) {
      throw StateError('The protected SQLCipher database path is unavailable.');
    }
    return path;
  }

  Future<Map<String, dynamic>> _sealKey(Uint8List databaseKey) async {
    final nonce = _aead.newNonce();
    final box = await _aead.encrypt(
      databaseKey,
      secretKey: SecretKey(_profileKey),
      nonce: nonce,
      aad: utf8.encode('$_aadPrefix$blobName'),
    );
    return <String, dynamic>{
      'v': 1,
      'n': base64Encode(box.nonce),
      'c': base64Encode(box.cipherText),
      'm': base64Encode(box.mac.bytes),
    };
  }

  Future<Uint8List> _unsealKey(Object? raw) async {
    if (raw is! Map ||
        raw['v'] != 1 ||
        raw['n'] is! String ||
        raw['c'] is! String ||
        raw['m'] is! String) {
      throw StateError('The SQLCipher database key is invalid. Recovery is required.');
    }
    try {
      final clear = await _aead.decrypt(
        SecretBox(
          base64Decode(raw['c'] as String),
          nonce: base64Decode(raw['n'] as String),
          mac: Mac(base64Decode(raw['m'] as String)),
        ),
        secretKey: SecretKey(_profileKey),
        aad: utf8.encode('$_aadPrefix$blobName'),
      );
      if (clear.length != 32) {
        clear.fillRange(0, clear.length, 0);
        throw StateError('The SQLCipher database key has an invalid length.');
      }
      return Uint8List.fromList(clear);
    } on StateError {
      rethrow;
    } catch (_) {
      throw StateError('The SQLCipher database key cannot be opened. Recovery is required.');
    }
  }

  Future<({Uint8List key, bool initialized})> _loadOrCreateDatabaseKey(
    String path,
  ) {
    return _withMetadataLock(() async {
      final container = await _readKeyContainer();
      final profiles = Map<String, dynamic>.from(container['profiles'] as Map);
      final entry = profiles[blobName];
      final databaseExists = await File(path).exists();

      if (entry == null) {
        if (databaseExists) {
          throw StateError(
            'An encrypted Signal database exists but its key metadata is missing. '
            'The database will not be replaced.',
          );
        }
        final key = Uint8List.fromList(
          List<int>.generate(32, (_) => Random.secure().nextInt(256)),
        );
        try {
          profiles[blobName] = <String, dynamic>{
            'wrapped': await _sealKey(key),
            'initialized': false,
          };
          container['profiles'] = profiles;
          await _writeKeyContainer(container);
          return (key: key, initialized: false);
        } catch (_) {
          key.fillRange(0, key.length, 0);
          rethrow;
        }
      }

      if (entry is! Map || entry['initialized'] is! bool) {
        throw StateError('SQLCipher profile metadata is malformed. Recovery is required.');
      }
      final initialized = entry['initialized'] as bool;
      if (initialized && !databaseExists) {
        throw StateError(
          'The protected Signal database is missing. A new identity will not be generated.',
        );
      }
      return (
        key: await _unsealKey(entry['wrapped']),
        initialized: initialized,
      );
    });
  }

  Future<Database> _openDatabase() {
    final existing = _databaseFuture;
    if (existing != null) return existing;
    final opening = _openAndValidate();
    _databaseFuture = opening;
    return opening.catchError((Object error, StackTrace stack) {
      if (identical(_databaseFuture, opening)) _databaseFuture = null;
      Error.throwWithStackTrace(error, stack);
    });
  }

  Future<void> _configure(Database db) async {
    await db.rawQuery('PRAGMA cipher_memory_security = ON');
    await db.rawQuery('PRAGMA secure_delete = ON');
    await db.rawQuery('PRAGMA foreign_keys = ON');
    await db.rawQuery('PRAGMA journal_mode = DELETE');
    await db.rawQuery('PRAGMA synchronous = FULL');
  }

  Future<Database> _openAndValidate() async {
    final path = await _databasePath();
    final keyMaterial = await _loadOrCreateDatabaseKey(path);
    final password = base64UrlEncode(keyMaterial.key);
    Database? database;
    try {
      database = await openDatabase(
        path,
        password: password,
        version: _schemaVersion,
        onConfigure: _configure,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE gost_kv (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE gost_meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)',
          );
        },
      );
      await _verifyIntegrity(database);

      Map<String, String>? legacyValuesForValidation;
      final marker = await database.query(
        'gost_meta',
        columns: <String>['value'],
        where: 'key = ?',
        whereArgs: <Object>['migration_complete'],
        limit: 1,
      );

      if (marker.isEmpty) {
        final legacy = ProfileScopedSecureStorage(
          blobKey: _profileKey,
          blobName: blobName,
          storage: _secureStorage,
        );
        try {
          legacyValuesForValidation = await legacy.readAll();
          await database.transaction((txn) async {
            for (final entry in legacyValuesForValidation!.entries) {
              await txn.insert(
                'gost_kv',
                <String, Object>{'key': entry.key, 'value': entry.value},
                conflictAlgorithm: ConflictAlgorithm.abort,
              );
            }
            await txn.insert(
              'gost_meta',
              <String, Object>{
                'key': 'schema_version',
                'value': _schemaVersion.toString(),
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
            await txn.insert(
              'gost_meta',
              <String, Object>{
                'key': 'migration_complete',
                'value': '1',
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          });
        } finally {
          await legacy.close();
        }
      } else if (marker.single['value'] != '1') {
        throw StateError('SQLCipher migration marker is invalid.');
      } else {
        legacyValuesForValidation = await _readLegacyValuesIfPresent();
      }

      await _verifyIntegrity(database);
      await database.close();
      database = null;

      // Reopen with the wrapped key before retiring the legacy records.
      database = await openDatabase(
        path,
        password: password,
        onConfigure: _configure,
      );
      await _verifyIntegrity(database);
      final reopenedMarker = await database.query(
        'gost_meta',
        columns: <String>['value'],
        where: 'key = ?',
        whereArgs: <Object>['migration_complete'],
        limit: 1,
      );
      if (reopenedMarker.length != 1 ||
          reopenedMarker.single['value'] != '1') {
        throw StateError('SQLCipher database failed its reopen validation.');
      }
      final schemaVersion = await database.query(
        'gost_meta',
        columns: <String>['value'],
        where: 'key = ?',
        whereArgs: <Object>['schema_version'],
        limit: 1,
      );
      if (schemaVersion.length != 1 ||
          schemaVersion.single['value'] != _schemaVersion.toString()) {
        throw StateError('SQLCipher schema version validation failed.');
      }
      await _validateSignalRecords(database);
      if (legacyValuesForValidation != null) {
        final rows = await database.query('gost_kv');
        final migrated = <String, String>{
          for (final row in rows) row['key'] as String: row['value'] as String,
        };
        final expected = legacyValuesForValidation;
        if (migrated.length != expected.length ||
            expected.entries.any((entry) => migrated[entry.key] != entry.value)) {
          throw StateError('SQLCipher migration did not preserve every profile record.');
        }
      }

      await _withMetadataLock(() async {
        final container = await _readKeyContainer();
        final profiles = Map<String, dynamic>.from(container['profiles'] as Map);
        final entry = profiles[blobName];
        if (entry is! Map) {
          throw StateError('SQLCipher key metadata disappeared during migration.');
        }
        profiles[blobName] = <String, dynamic>{
          'wrapped': entry['wrapped'],
          'initialized': true,
        };
        container['profiles'] = profiles;
        await _writeKeyContainer(container);
      });

      final legacy = ProfileScopedSecureStorage(
        blobKey: _profileKey,
        blobName: blobName,
        storage: _secureStorage,
      );
      try {
        await legacy.retireLegacyProfileData();
      } finally {
        await legacy.close();
      }
      return database;
    } catch (_) {
      await database?.close();
      _databaseFuture = null;
      rethrow;
    } finally {
      keyMaterial.key.fillRange(0, keyMaterial.key.length, 0);
    }
  }

  Future<Map<String, String>?> _readLegacyValuesIfPresent() async {
    final raw = await _secureStorage.read(
      key: ProfileScopedSecureStorage.storageContainerKey,
    );
    if (raw == null) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw StateError('Legacy profile container is invalid.');
    }
    final container = Map<String, dynamic>.from(decoded);
    if (!container.containsKey(blobName)) return null;
    final legacy = ProfileScopedSecureStorage(
      blobKey: _profileKey,
      blobName: blobName,
      storage: _secureStorage,
    );
    try {
      return await legacy.readAll();
    } finally {
      await legacy.close();
    }
  }
  Future<void> _validateSignalRecords(Database database) async {
    final rows = await database.query('gost_kv');
    final values = <String, String>{
      for (final row in rows) row['key'] as String: row['value'] as String,
    };
    if (!values.keys.any((key) => key.startsWith('gost.signal.'))) return;
    await LibSignal.init();
    final identity = values['gost.signal.identity.v1'];
    if (identity != null) {
      final record = IdentityKeyPair.deserialize(bytes: base64Decode(identity));
      record.dispose();
    }
    final registration = values['gost.signal.registration.v1'];
    if (registration != null) {
      final id = int.tryParse(registration);
      if (id == null || id < 1 || id > 16380) {
        throw StateError('Migrated Signal registration ID is invalid.');
      }
    }
    for (final entry in values.entries) {
      final key = entry.key;
      final encoded = entry.value;
      if (key.startsWith('gost.signal.session.v1.')) {
        final record = SessionRecord.deserialize(bytes: base64Decode(encoded));
        record.dispose();
      } else if (key.startsWith('gost.signal.remote-identity.v1.')) {
        final record = PublicKey.deserialize(bytes: base64Decode(encoded));
        record.dispose();
      } else if (key.startsWith('gost.signal.prekey.')) {
        final record = PreKeyRecord.deserialize(bytes: base64Decode(encoded));
        try {
          final id = int.tryParse(key.substring('gost.signal.prekey.'.length));
          if (id == null || record.id() != id) {
            throw StateError('Migrated Signal pre-key ID does not match its record.');
          }
        } finally {
          record.dispose();
        }
      } else if (key.startsWith('gost.signal.signed-prekey.') &&
          key != 'gost.signal.signed-prekey.v1') {
        final record = SignedPreKeyRecord.deserialize(bytes: base64Decode(encoded));
        try {
          final id = int.tryParse(key.substring('gost.signal.signed-prekey.'.length));
          if (id == null || record.id() != id) {
            throw StateError('Migrated signed pre-key ID does not match its record.');
          }
        } finally {
          record.dispose();
        }
      } else if (key.startsWith('gost.signal.kyber-prekey.') &&
          key != 'gost.signal.kyber-prekey.v1') {
        final record = KyberPreKeyRecord.deserialize(bytes: base64Decode(encoded));
        try {
          final id = int.tryParse(key.substring('gost.signal.kyber-prekey.'.length));
          if (id == null || record.id() != id) {
            throw StateError('Migrated Kyber pre-key ID does not match its record.');
          }
        } finally {
          record.dispose();
        }
      } else if (key.startsWith('gost.signal.kyber-agreement.')) {
        if (encoded != '1') {
          throw StateError('Migrated Kyber replay marker is invalid.');
        }
      } else if (key.startsWith('gost.signal.sender-key.v1.')) {
        if (base64Decode(encoded).isEmpty) {
          throw StateError('Migrated sender-key record is empty.');
        }
      }
    }
  }
  Future<void> _verifyIntegrity(Database database) async {
    final quick = await database.rawQuery('PRAGMA quick_check');
    if (quick.isEmpty ||
        quick.any((row) => row.values.any((value) => value != 'ok'))) {
      throw StateError('SQLCipher database integrity check failed.');
    }
    final cipher = await database.rawQuery('PRAGMA cipher_integrity_check');
    if (cipher.isNotEmpty &&
        cipher.any((row) => row.values.any((value) => value != 'ok'))) {
      throw StateError('SQLCipher encrypted-page integrity check failed.');
    }
  }

  Future<DatabaseExecutor> _executor() async {
    final context = Zone.current[_transactionZoneKey];
    if (context is _SqlTransactionContext &&
        context.active &&
        identical(context.owner, this)) {
      return context.executor;
    }
    return _openDatabase();
  }

  @override
  Future<String?> read({required String key}) => _withLock(() async {
        final executor = await _executor();
        final rows = await executor.query(
          'gost_kv',
          columns: <String>['value'],
          where: 'key = ?',
          whereArgs: <Object>[key],
          limit: 1,
        );
        return rows.isEmpty ? null : rows.single['value'] as String;
      });

  @override
  Future<void> write({required String key, required String value}) =>
      _withLock(() async {
        final executor = await _executor();
        await executor.insert(
          'gost_kv',
          <String, Object>{'key': key, 'value': value},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      });

  @override
  Future<void> delete({required String key}) => _withLock(() async {
        final executor = await _executor();
        await executor.delete(
          'gost_kv',
          where: 'key = ?',
          whereArgs: <Object>[key],
        );
      });

  @override
  Future<bool> containsKey({required String key}) => _withLock(() async {
        final executor = await _executor();
        final rows = await executor.query(
          'gost_kv',
          columns: <String>['key'],
          where: 'key = ?',
          whereArgs: <Object>[key],
          limit: 1,
        );
        return rows.isNotEmpty;
      });

  @override
  Future<Map<String, String>> readAll() => _withLock(() async {
        final executor = await _executor();
        final rows = await executor.query('gost_kv');
        return <String, String>{
          for (final row in rows) row['key'] as String: row['value'] as String,
        };
      });

  @override
  Future<void> replaceAll(Map<String, String> values) => transaction(() async {
        final executor = await _executor();
        await executor.delete('gost_kv');
        for (final entry in values.entries) {
          await executor.insert(
            'gost_kv',
            <String, Object>{'key': entry.key, 'value': entry.value},
          );
        }
      });

  @override
  Future<T> transaction<T>(Future<T> Function() action) {
    final context = Zone.current[_transactionZoneKey];
    if (context is _SqlTransactionContext &&
        context.active &&
        identical(context.owner, this)) {
      return action();
    }
    return _withLock(() async {
      final database = await _openDatabase();
      return database.transaction((txn) async {
        final transactionContext = _SqlTransactionContext(this, txn);
        try {
          return await runZoned(
            action,
            zoneValues: <Object, Object>{
              _transactionZoneKey: transactionContext,
            },
          );
        } finally {
          transactionContext.active = false;
        }
      });
    });
  }

  @override
  Future<void> close() {
    final existing = _closeFuture;
    if (existing != null) return existing;
    _closed = true;
    final closing = _closeAndWipe();
    _closeFuture = closing;
    return closing;
  }

  Future<void> _closeAndWipe() async {
    try {
      await _tail;
      final future = _databaseFuture;
      if (future != null) {
        final database = await future;
        await database.close();
      }
    } finally {
      _profileKey.fillRange(0, _profileKey.length, 0);
    }
  }

  @override
  void dispose() {
    unawaited(close().catchError((_) {}));
  }
}

class _SqlTransactionContext {
  _SqlTransactionContext(this.owner, this.executor);

  final SqlCipherProfileStorage owner;
  final DatabaseExecutor executor;
  bool active = true;
}
