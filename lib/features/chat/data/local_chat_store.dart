import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
class LocalChatStore {
  LocalChatStore._();
  static final LocalChatStore instance = LocalChatStore._();
  static const _contactsKey = 'gost.contacts.v1';
  static const _messagesKey = 'gost.messages.v1';
  static const _settingsKey = 'gost.settings.v1';
  Future<List<Map<String, dynamic>>> contacts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_contactsKey);
    if (raw == null) {
      final seed = [
        {'id':'alex','name':'Alex','createdAt':DateTime.now().millisecondsSinceEpoch},
        {'id':'family','name':'Familjegruppen','createdAt':DateTime.now().millisecondsSinceEpoch},
        {'id':'robin','name':'Robin','createdAt':DateTime.now().millisecondsSinceEpoch},
      ];
      await prefs.setString(_contactsKey, jsonEncode(seed));
      return seed;
    }
    return _decodeList(raw);
  }
  Future<void> saveContacts(List<Map<String, dynamic>> value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_contactsKey, jsonEncode(value));
  }
  Future<List<Map<String, dynamic>>> messages(String contactId) async {
    final prefs = await SharedPreferences.getInstance();
    final all = _decodeMap(prefs.getString(_messagesKey));
    return List<Map<String, dynamic>>.from(all[contactId] as List? ?? const []);
  }
  Future<void> saveMessages(String contactId, List<Map<String, dynamic>> messages) async {
    final prefs = await SharedPreferences.getInstance();
    final all = _decodeMap(prefs.getString(_messagesKey));
    all[contactId] = messages;
    await prefs.setString(_messagesKey, jsonEncode(all));
  }
  Future<Map<String, dynamic>> settings() async {
    final prefs = await SharedPreferences.getInstance();
    return _decodeMap(prefs.getString(_settingsKey));
  }
  Future<void> saveSettings(Map<String, dynamic> value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_settingsKey, jsonEncode(value));
  }
  List<Map<String, dynamic>> _decodeList(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return [];
    return decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }
  Map<String, dynamic> _decodeMap(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    final decoded = jsonDecode(raw);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : {};
  }
}
