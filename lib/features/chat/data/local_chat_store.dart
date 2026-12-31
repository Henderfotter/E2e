import 'dart:convert';

import '../../../security/duress/duress_profile_storage_context.dart';
import '../../../security/gost_key_value_store.dart';

/// All user chat metadata is stored inside the currently unlocked vault
/// profile's authenticated-encryption envelope. No global preferences.
class LocalChatStore {
  LocalChatStore._();

  static final LocalChatStore instance = LocalChatStore._();

  static const _contactsKey = 'gost.contacts.v1';
  static const _messagesKey = 'gost.messages.v1';
  static const _settingsKey = 'gost.settings.v1';

  GostKeyValueStore get _storage => DuressProfileStorageContext.instance.storage;

  Future<List<Map<String, dynamic>>> contacts() async {
    final raw = await _storage.read(key: _contactsKey);
    if (raw == null) {
      const empty = <Map<String, dynamic>>[];
      await _storage.write(key: _contactsKey, value: jsonEncode(empty));
      return empty;
    }
    return _decodeList(raw);
  }

  Future<void> saveContacts(List<Map<String, dynamic>> value) =>
      _storage.write(key: _contactsKey, value: jsonEncode(value));

  Future<List<Map<String, dynamic>>> messages(String contactId) async {
    final raw = await _storage.read(key: _messagesKey);
    final all = _decodeMap(raw);
    return List<Map<String, dynamic>>.from(all[contactId] as List? ?? const []);
  }

  Future<void> saveMessages(
    String contactId,
    List<Map<String, dynamic>> messages,
  ) async {
    final raw = await _storage.read(key: _messagesKey) as String?;
    final all = _decodeMap(raw);
    all[contactId] = messages;
    await _storage.write(key: _messagesKey, value: jsonEncode(all));
  }

  Future<Map<String, dynamic>> settings() async {
    final raw = await _storage.read(key: _settingsKey);
    return _decodeMap(raw);
  }

  Future<void> saveSettings(Map<String, dynamic> value) =>
      _storage.write(key: _settingsKey, value: jsonEncode(value));

  List<Map<String, dynamic>> _decodeList(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return [];
    return decoded
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Map<String, dynamic> _decodeMap(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    final decoded = jsonDecode(raw);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : {};
  }
}
