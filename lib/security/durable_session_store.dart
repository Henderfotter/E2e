import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:libsignal/libsignal.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_sqlcipher/sqflite.dart';

/// SQLCipher-backed SessionStore.
///
/// SessionRecord contains both the classical Double Ratchet and SPQR state.
/// Keep the record opaque: never split, rewrite, or partially restore its
/// serialized bytes. Each storeSession call commits one complete record before
/// libsignal returns the ciphertext/plaintext to its caller.
class DurableSessionStore implements SessionStore {
  DurableSessionStore({FlutterSecureStorage? secureStorage})
      : _secureStorage = secureStorage ?? const FlutterSecureStorage();

  static const _databaseName = 'gost_signal_sessions.db';
  static const _passwordKey = 'gost.signal.session-db-password.v1';
  static const _readyKey = 'gost.signal.session-db-ready.v1';
  static const _legacySessionPrefix = 'gost.signal.session.v1.';
  static const _table = 'signal_sessions';

  final FlutterSecureStorage _secureStorage;
  Database? _db;

  bool get isReady => _db != null;

  Future<void> initialize() async {
    if (_db != null) return;

    final directory = await getDatabasesPath();
    final databasePath = p.join(directory, _databaseName);
    final databaseFile = File(databasePath);
    final savedPassword = await _secureStorage.read(key: _passwordKey);
    final wasReady = await _secureStorage.read(key: _readyKey) == '1';

    // Never silently generate a new key for an existing encrypted database:
    // that would turn a key-store failure into apparent data loss.
    final databaseExists = await databaseFile.exists();
    if (savedPassword == null && databaseExists) {
      throw StateError(
        'Gost session database exists but its encryption key is missing. '
        'Refusing to overwrite or reset Signal ratchet state.',
      );
    }
    if (wasReady && !databaseExists) {
      throw StateError(
        'Gost session database is missing after prior initialization. '
        'Refusing to recreate ratchet state from an empty database.',
      );
    }

    final password = savedPassword ?? _newPassword();
    if (savedPassword == null) {
      await _secureStorage.write(key: _passwordKey, value: password);
      final persisted = await _secureStorage.read(key: _passwordKey);
      if (persisted != password) {
        throw StateError('Could not persist the Gost session database key.');
      }
    }

    _db = await openDatabase(
      databasePath,
      password: password,
      version: 1,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
        await db.execute('PRAGMA synchronous = FULL');
        await db.execute('PRAGMA journal_mode = DELETE');
        await db.execute('PRAGMA secure_delete = ON');
        await db.execute('PRAGMA cipher_memory_security = ON');
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE $_table (
            name TEXT NOT NULL,
            device_id INTEGER NOT NULL,
            record BLOB NOT NULL,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY (name, device_id)
          )
        ''');
      },
    );
    await _secureStorage.write(key: _readyKey, value: '1');
    if (await _secureStorage.read(key: _readyKey) != '1') {
      throw StateError('Could not persist the Gost session database marker.');
    }
    await _migrateLegacySessionRecords();
  }

  /// Migrate the previous secure-storage SessionStore exactly once, idempotently.
  /// If the app is interrupted after the SQL transaction but before old keys
  /// are deleted, the next launch safely replaces the same rows.
  Future<void> _migrateLegacySessionRecords() async {
    final legacy = await _secureStorage.readAll();
    final entries = legacy.entries
        .where((entry) => entry.key.startsWith(_legacySessionPrefix))
        .toList();
    if (entries.isEmpty) return;

    final migrated = <Map<String, Object?>>[];
    for (final entry in entries) {
      final address = entry.key.substring(_legacySessionPrefix.length);
      final separator = address.lastIndexOf('.');
      if (separator <= 0) {
        throw StateError('A legacy Signal session key is malformed.');
      }
      final name = Uri.decodeComponent(address.substring(0, separator));
      final deviceId = int.tryParse(address.substring(separator + 1));
      if (deviceId == null || deviceId <= 0) {
        throw StateError('A legacy Signal session device ID is malformed.');
      }
      final bytes = base64Decode(entry.value);
      // Validate before copying any legacy record into the new database.
      final validatedRecord = SessionRecord.deserialize(bytes: bytes);
      validatedRecord.dispose();
      migrated.add({
        'name': name,
        'device_id': deviceId,
        'record': bytes,
        'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      });
    }

    await _database.transaction((txn) async {
      for (final row in migrated) {
        await txn.insert(
          _table,
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });

    // Delete legacy copies only after the SQLCipher transaction commits.
    for (final entry in entries) {
      await _secureStorage.delete(key: entry.key);
    }
  }

  String _newPassword() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64UrlEncode(bytes);
  }

  Database get _database {
    final db = _db;
    if (db == null) {
      throw StateError('DurableSessionStore.initialize() must be called first.');
    }
    return db;
  }

  @override
  Future<SessionRecord?> loadSession(ProtocolAddress address) async {
    final rows = await _database.query(
      _table,
      columns: ['record'],
      where: 'name = ? AND device_id = ?',
      whereArgs: [address.name(), address.deviceId()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final bytes = Uint8List.fromList(rows.single['record'] as List<int>);
    return SessionRecord.deserialize(bytes: bytes);
  }

  @override
  Future<void> storeSession(ProtocolAddress address, SessionRecord record) async {
    final bytes = record.serialize();
    await _database.transaction((txn) async {
      await txn.insert(
        _table,
        {
          'name': address.name(),
          'device_id': address.deviceId(),
          'record': bytes,
          'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  @override
  Future<bool> containsSession(ProtocolAddress address) async {
    final rows = await _database.query(
      _table,
      columns: ['name'],
      where: 'name = ? AND device_id = ?',
      whereArgs: [address.name(), address.deviceId()],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  @override
  Future<void> deleteSession(ProtocolAddress address) async {
    await _database.transaction((txn) async {
      await txn.delete(
        _table,
        where: 'name = ? AND device_id = ?',
        whereArgs: [address.name(), address.deviceId()],
      );
    });
  }

  @override
  Future<void> deleteAllSessions(String name) async {
    await _database.transaction((txn) async {
      await txn.delete(_table, where: 'name = ?', whereArgs: [name]);
    });
  }

  @override
  Future<List<int>> getSubDeviceSessions(String name) async {
    final rows = await _database.query(
      _table,
      columns: ['device_id'],
      where: 'name = ?',
      whereArgs: [name],
    );
    return rows.map((row) => row['device_id'] as int).toList();
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null) await db.close();
  }
}
