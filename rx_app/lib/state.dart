import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

/// Who is signed in. The token stays in the phone's keystore.
class Session extends ChangeNotifier {
  Session(this.api);
  final Api api;
  static const _storage = FlutterSecureStorage();
  static const _key = 'device_token';

  bool get signedIn => api.token != null;
  String name = '', mobile = '', email = '';

  Future<void> restore() async {
    try {
      api.token = await _storage.read(key: _key);
    } catch (_) {
      api.token = null; // an unreadable keystore only means signing in again
    }
    if (signedIn) unawaited(refresh());
  }

  Future<void> refresh() async {
    try {
      _set(await api.get('account.me') as Json);
    } on ApiException catch (e) {
      if (e.signedOut) await forget();
    }
  }

  void _set(Json me) {
    name = me['name'] as String;
    mobile = me['mobile'] as String;
    email = me['email'] as String;
    notifyListeners();
  }

  Future<void> signIn(String mobile, String code) async {
    final r = await api.post('account.verify_otp', {
      'mobile': mobile,
      'code': code,
      'device': defaultTargetPlatform.name,
    });
    api.token = r['token'] as String;
    try {
      await _storage.write(key: _key, value: api.token);
    } catch (_) {
      // Signed in for this run only.
    }
    await refresh();
    notifyListeners();
  }

  Future<void> saveProfile(String name, String email) async =>
      _set(await api.post('account.update_profile', {'name': name, 'email': email}) as Json);

  Future<void> signOut() async {
    try {
      await api.post('account.logout');
    } on ApiException {
      // The phone forgets the token either way.
    }
    await forget();
  }

  Future<void> deleteAccount() async {
    await api.post('account.delete_account');
    await forget();
  }

  Future<void> forget() async {
    api.token = null;
    name = mobile = email = '';
    notifyListeners();
    try {
      await _storage.delete(key: _key);
    } catch (_) {}
  }
}

/// What the customer wants. Prices always come from the server.
class Cart extends ChangeNotifier {
  Cart(this.api);
  final Api api;
  final Map<String, int> items = {};
  String coupon = '';
  bool useWallet = false;
  Quote? quote;
  String? error;
  bool loading = false;
  int _request = 0;

  int get count => items.values.fold(0, (a, b) => a + b);
  int qty(String code) => items[code] ?? 0;
  List<Json> get payload => [
    for (final e in items.entries) {'item_code': e.key, 'qty': e.value},
  ];

  /// Everything that sets the price. The same values go to the quote and to the order.
  Json get request => {'items': payload, 'coupon': coupon, 'use_wallet': useWallet};

  Future<void> setCoupon(String code) {
    coupon = code.trim().toUpperCase();
    return refresh();
  }

  Future<void> setUseWallet(bool on) {
    useWallet = on;
    return refresh();
  }

  Future<void> restore() async {
    try {
      final saved = (await SharedPreferences.getInstance()).getString('cart');
      if (saved != null) items.addAll((jsonDecode(saved) as Json).cast<String, int>());
    } catch (_) {
      // Unreadable storage only means starting with an empty cart.
    }
    if (items.isNotEmpty) unawaited(refresh());
  }

  Future<void> set(String code, int qty) async {
    if (qty <= 0) {
      items.remove(code);
    } else {
      items[code] = qty;
    }
    await _changed();
  }

  Future<void> swap(Product from, Product to) async {
    final packs = to.packsToReplace(from, qty(from.code));
    items.remove(from.code);
    items[to.code] = qty(to.code) + packs;
    await _changed();
  }

  Future<void> addAll(Map<String, int> more) async {
    more.forEach((code, n) => items[code] = n);
    await _changed();
  }

  Future<void> clear() async {
    items.clear();
    coupon = '';
    useWallet = false;
    await _changed();
  }

  Future<void> _save() async {
    try {
      await (await SharedPreferences.getInstance()).setString('cart', jsonEncode(items));
    } catch (_) {
      // Kept for this run only.
    }
  }

  Future<void> _changed() async {
    notifyListeners();
    unawaited(_save());
    await refresh();
  }

  Future<void> refresh() async {
    final id = ++_request;
    error = null;
    if (items.isEmpty) {
      quote = null;
      loading = false;
      notifyListeners();
      return;
    }
    loading = true;
    notifyListeners();
    try {
      final q = Quote(await api.post('order.quote', request) as Json);
      if (id != _request) return; // a newer change is on its way
      quote = q;
    } on ApiException catch (e) {
      if (id != _request) return;
      error = e.message;
    }
    loading = false;
    notifyListeners();
  }
}
