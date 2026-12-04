import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// What the phone remembers: stores visited, orders made and the customer's own data. Nothing leaves it.
class Memory {
  static Future<List<Json>> _list(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(key) ?? []).map((item) => jsonDecode(item) as Json).toList();
  }

  static Future<void> _remember(String key, Json item, String id, int keep) async {
    final prefs = await SharedPreferences.getInstance();
    final others = (await _list(key)).where((old) => old[id] != item[id]);
    await prefs.setStringList(key, [item, ...others].take(keep).map(jsonEncode).toList());
  }

  static Future<List<Json>> stores() => _list('stores');
  static Future<void> rememberStore(String slug, String name, String? logoUrl) =>
      _remember('stores', {'slug': slug, 'name': name, 'logoUrl': logoUrl}, 'slug', 12);

  static Future<List<Json>> orders() => _list('orders');
  static Future<void> rememberOrder(String code, String slug, String store, int totalInCents, List<Json> items) => _remember(
    'orders',
    {'code': code, 'slug': slug, 'store': store, 'totalInCents': totalInCents, 'at': DateTime.now().toIso8601String(), 'items': items},
    'code',
    30,
  );

  static Future<Json> customer() async {
    final raw = (await SharedPreferences.getInstance()).getString('customer');
    return raw == null ? {} : jsonDecode(raw) as Json;
  }

  static Future<void> saveCustomer(Json data) async => (await SharedPreferences.getInstance()).setString('customer', jsonEncode(data));
}

/// The team session, kept in the phone's secure storage.
class SessionStore {
  static const _storage = FlutterSecureStorage();
  static const _key = 'team-session';

  static Future<Json?> load() async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return null;
    final session = jsonDecode(raw) as Json;
    final expires = DateTime.tryParse('${session['expiresAt']}');
    return expires == null || expires.isBefore(DateTime.now()) ? null : session;
  }

  static Future<void> save(Json session) => _storage.write(key: _key, value: jsonEncode(session));
  static Future<void> clear() => _storage.delete(key: _key);
}
