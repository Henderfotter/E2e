import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:libsignal/libsignal.dart';
import 'package:sqlite3/sqlite3.dart';

import 'signal_storage_keys.dart';

/// SQLCipher-backed record store shared by all six libsignal adapters.
///
/// The key is applied immediately after opening the connection. The runtime
/// refuses to continue unless SQLCipher is actually loaded; plain SQLite is
/// never accepted as a fallback.
final class SignalEncryptedDatabase {
  SignalEncryptedDatabase._(
    this._database,
    this._recordCipher,
  );

  static final Object _transactionZoneKey = Object();

  final Database _database;
  final Aes256GcmSiv _recordCipher;
  final Random _random = Random.secure();
  Future<void> _tail = Future<void>.value();
  bool _closed = false;
  bool _transactionActive = false;

  static SignalEncryptedDatabase open({
    required String path,
    required SignalStorageKeys keys,
  }) {
    final database = sqlite3.open(path);
    try {
      _configure(database, keys.databaseKey);
      final cipher = Aes256GcmSiv(key: keys.recordSealingKey);
      final result = SignalEncryptedDatabase._(database, cipher);
      result._createSchema();
      return result;
    } catch (_) {
      database.close();
      rethrow;
    }
  }

  /// In-memory SQLCipher connection for native integration tests only.
  static SignalEncryptedDatabase openInMemory({
    required SignalStorageKeys keys,
  }) {
    final database = sqlite3.openInMemory();
    try {
      _configure(database, keys.databaseKey);
      final cipher = Aes256GcmSiv(key: keys.recordSealingKey);
      final result = SignalEncryptedDatabase._(database, cipher);
      result._createSchema();
      return result;
    } catch (_) {
      database.close();
      rethrow;
    }
  }

  static void _configure(Database database, List<int> key) {
    if (key.length != 32) {
      throw const SignalStorageDatabaseException(
        'SQLCipher key must contain exactly 32 bytes.',
      );
    }
    final hexKey = key.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

    // The value is hex encoded, so no user-controlled SQL syntax is possible.
    database.execute('PRAGMA key = "x\'$hexKey\'";');

    final cipherVersion = database.select('PRAGMA cipher_version;');
    if (cipherVersion.isEmpty ||
        cipherVersion.first.values.isEmpty ||
        cipherVersion.first.values.first is! String ||
        (cipherVersion.first.values.first as String).trim().isEmpty) {
      throw const SignalStorageDatabaseException(
        'SQLCipher is unavailable; refusing to open an unencrypted database.',
      );
    }

    // Force authentication of the key before any schema changes. A wrong key
    // must fail here rather than being mistaken for a new empty database.
    database.select('SELECT count(*) FROM sqlite_master;');
    database.execute('PRAGMA cipher_memory_security = ON;');
    database.execute('PRAGMA journal_mode = WAL;');
    database.execute('PRAGMA synchronous = FULL;');
    database.execute('PRAGMA foreign_keys = ON;');
  }

  void _createSchema() {
    _database.execute('''
      CREATE TABLE IF NOT EXISTS signal_records (
        store_name TEXT NOT NULL,
        record_key TEXT NOT NULL,
        nonce BLOB NOT NULL,
        sealed_value BLOB NOT NULL,
        PRIMARY KEY (store_name, record_key)
      ) WITHOUT ROWID;
    ''');
    _database.execute('''
      CREATE TABLE IF NOT EXISTS signal_metadata (
        metadata_key TEXT PRIMARY KEY NOT NULL,
        nonce BLOB NOT NULL,
        sealed_value BLOB NOT NULL
      ) WITHOUT ROWID;
    ''');
    _database.execute('''
      CREATE TABLE IF NOT EXISTS signal_kyber_usage (
        kyber_pre_key_id INTEGER NOT NULL,
        signed_pre_key_id INTEGER NOT NULL,
        base_key BLOB NOT NULL,
        PRIMARY KEY (kyber_pre_key_id, signed_pre_key_id, base_key)
      ) WITHOUT ROWID;
    ''');
  }

  /// Runs the full asynchronous Signal operation in one SQLite transaction.
  ///
  /// Store calls made from this Dart async zone share the same transaction.
  /// Calls outside it are queued behind the transaction and execute in their
  /// own durable SQLite autocommit operation.
  Future<T> runInTransaction<T>(Future<T> Function() operation) {
    if (_closed) {
      return Future<T>.error(
        const SignalStorageDatabaseException('Database is closed.'),
      );
    }
    // libsignal crosses a Rust FFI callback boundary. Dart Zone values are
    // not guaranteed to survive that boundary, so callback store operations
    // must join the one active transaction through this connection-scoped
    // flag. Signal protocol operations must be globally serialized while a
    // transaction is active (see SignalOperationLocks).
    if (_transactionActive) return operation();
    return _exclusive(() async {
      if (_closed) {
        throw const SignalStorageDatabaseException('Database is closed.');
      }
      _database.execute('BEGIN IMMEDIATE;');
      _transactionActive = true;
      try {
        final value = await runZoned(
          operation,
          zoneValues: {_transactionZoneKey: this},
        );
        _database.execute('COMMIT;');
        return value;
      } catch (_) {
        try {
          _database.execute('ROLLBACK;');
        } catch (_) {
          // Preserve the original operation/commit error.
        }
        rethrow;
      } finally {
        _transactionActive = false;
      }
    });
  }

  Future<void> putRecord({
    required String store,
    required String key,
    required List<int> value,
  }) =>
      _withDatabase(() {
        final nonce = List<int>.generate(12, (_) => _random.nextInt(256));
        final aad = _associatedData(store, key);
        final sealed = _recordCipher.encrypt(
          plaintext: value,
          nonce: nonce,
          associatedData: aad,
        );
        _database.execute(
          '''
          INSERT INTO signal_records(store_name, record_key, nonce, sealed_value)
          VALUES (?, ?, ?, ?)
          ON CONFLICT(store_name, record_key) DO UPDATE SET
            nonce = excluded.nonce,
            sealed_value = excluded.sealed_value;
          ''',
          [store, key, Uint8List.fromList(nonce), sealed],
        );
      });

  Future<Uint8List?> getRecord({
    required String store,
    required String key,
  }) =>
      _withDatabase(() {
        final rows = _database.select(
          'SELECT nonce, sealed_value FROM signal_records '
          'WHERE store_name = ? AND record_key = ?;',
          [store, key],
        );
        if (rows.isEmpty) return null;
        final row = rows.first;
        final nonce = row['nonce'] as Uint8List;
        final sealed = row['sealed_value'] as Uint8List;
        return _recordCipher.decrypt(
          ciphertext: sealed,
          nonce: nonce,
          associatedData: _associatedData(store, key),
        );
      });

  Future<void> deleteRecord({
    required String store,
    required String key,
  }) =>
      _withDatabase(() {
        _database.execute(
          'DELETE FROM signal_records WHERE store_name = ? AND record_key = ?;',
          [store, key],
        );
      });

  Future<List<String>> listRecordKeys({required String store}) =>
      _withDatabase(() {
        final rows = _database.select(
          'SELECT record_key FROM signal_records WHERE store_name = ? '
          'ORDER BY record_key;',
          [store],
        );
        return rows.map((row) => row['record_key'] as String).toList();
      });

  Future<Uint8List?> getMetadata(String key) =>
      _withDatabase(() {
        final rows = _database.select(
          'SELECT nonce, sealed_value FROM signal_metadata WHERE metadata_key = ?;',
          [key],
        );
        if (rows.isEmpty) return null;
        final row = rows.first;
        return _recordCipher.decrypt(
          ciphertext: row['sealed_value'] as Uint8List,
          nonce: row['nonce'] as Uint8List,
          associatedData: _associatedData('metadata', key),
        );
      });

  Future<void> putMetadata(String key, List<int> value) =>
      _withDatabase(() {
        final nonce = List<int>.generate(12, (_) => _random.nextInt(256));
        final sealed = _recordCipher.encrypt(
          plaintext: value,
          nonce: nonce,
          associatedData: _associatedData('metadata', key),
        );
        _database.execute(
          '''
          INSERT INTO signal_metadata(metadata_key, nonce, sealed_value)
          VALUES (?, ?, ?)
          ON CONFLICT(metadata_key) DO UPDATE SET
            nonce = excluded.nonce,
            sealed_value = excluded.sealed_value;
          ''',
          [key, Uint8List.fromList(nonce), sealed],
        );
      });

  /// Atomically records a PQXDH replay tuple. Returns false if already present.
  Future<bool> recordKyberAgreement({
    required int kyberPreKeyId,
    required int signedPreKeyId,
    required List<int> baseKey,
  }) =>
      _withDatabase(() {
        _database.execute(
          '''
          INSERT OR IGNORE INTO signal_kyber_usage(
            kyber_pre_key_id, signed_pre_key_id, base_key
          ) VALUES (?, ?, ?);
          ''',
          [kyberPreKeyId, signedPreKeyId, Uint8List.fromList(baseKey)],
        );
        return _database.select('SELECT changes() AS changed;').first['changed'] == 1;
      });

  Future<T> _withDatabase<T>(T Function() operation) {
    if (_closed) {
      return Future<T>.error(
        const SignalStorageDatabaseException('Database is closed.'),
      );
    }
    if (_transactionActive ||
        identical(Zone.current[_transactionZoneKey], this)) {
      try {
        return Future<T>.value(operation());
      } catch (error, stack) {
        return Future<T>.error(error, stack);
      }
    }
    return _exclusive(() {
      if (_closed) {
        throw const SignalStorageDatabaseException('Database is closed.');
      }
      return Future<T>.sync(operation);
    });
  }

  Future<T> _exclusive<T>(Future<T> Function() operation) async {
    final previous = _tail;
    final release = Completer<void>();
    _tail = release.future;
    await previous;
    try {
      return await operation();
    } finally {
      release.complete();
    }
  }

  List<int> _associatedData(String store, String key) =>
      utf8.encode('gost-signal-record-v1:${store.length}:$store:${key.length}:$key');

  Future<void> close() async {
    if (_closed) return;
    await _exclusive(() async {
      if (_closed) return;
      _closed = true;
      _database.close();
    });
  }
}

final class SignalStorageDatabaseException implements Exception {
  const SignalStorageDatabaseException(this.message);

  final String message;

  @override
  String toString() => 'SignalStorageDatabaseException: $message';
}
