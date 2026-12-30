import 'dart:convert';

import 'package:flutter/services.dart';

import 'api.dart';

/// Stands in for ERPNext when no API_URL is set, using sample products copied from a test site.
/// It follows the same rules as `rx_store`, but nothing leaves the phone and nothing is kept.
class DemoApi extends Api {
  Json? _data;
  Json _me = {'name': '', 'mobile': '', 'email': ''};
  final List<Json> _addresses = [], _orders = [], _prescriptions = [];
  final List<Json> _messages = [], _consultations = [], _wallet = [];
  bool _usedCode = false;
  final Map<String, Uint8List> _pages = {};
  int _next = 1;

  Future<Json> _load() async => _data ??= jsonDecode(await rootBundle.loadString('assets/demo.json')) as Json;
  Json _find(String code) => (_data!['products'] as Json)[code] as Json;
  List<Json> _all() => [for (final p in (_data!['products'] as Json).values) (p as Json)['product'] as Json];
  String _date([int days = 0]) => DateTime.now().add(Duration(days: days)).toIso8601String().substring(0, 10);

  @override
  Future<dynamic> get(String method, [Map<String, String> query = const {}]) async {
    await _load();
    switch (method) {
      case 'store.home':
        final again = {
          for (final o in _orders)
            for (final l in o['lines'] as List) l['item_code'],
        };
        return {
          ..._data!['home'] as Json,
          'buy_again': _all().where((p) => again.contains(p['item_code'])).toList(),
          'unread': _messages.where((m) => m['is_read'] == 0).length,
        };
      case 'store.search':
        if (query['start'] != '0') return <Json>[];
        final words = (query['q'] ?? '').toLowerCase().split(' ').where((w) => w.isNotEmpty);
        return _all().where((p) {
          final text = '${p['name']} ${p['composition']} ${p['manufacturer']}'.toLowerCase();
          final category = query['category'];
          return words.every(text.contains) && (category == null || p['category'] == category);
        }).toList();
      case 'store.product':
        return _find(query['item_code']!);
      case 'account.me':
        if (_me['mobile'] == '') throw ApiException('Sign in to continue.', signedOut: true);
        return _me;
      case 'account.notifications':
        return [for (final m in _messages) Map.of(m)];
      case 'account.wallet':
        return _walletView();
      case 'order.coupons':
        return _data!['coupons'];
      case 'consultation.doctors':
        return [_doctor()];
      case 'consultation.mine':
        return _consultations.map(_consult).toList();
      case 'consultation.get':
        return _consult(_consultations.firstWhere((c) => c['name'] == query['name']));
      case 'account.addresses':
        return _addresses;
      case 'prescription.mine':
        return _prescriptions;
      case 'order.history':
        return [
          for (final o in _orders.map(_advance))
            {
              ...o,
              'items': [for (final l in o['lines'] as List) l['name']],
            },
        ];
      case 'order.get':
        return _advance(_orders.firstWhere((o) => o['name'] == query['name']));
    }
    throw ApiException('Not available in the demo.');
  }

  void _notify(String title, String body, String screen, String reference) => _messages.insert(0, {
    'title': title,
    'body': body,
    'screen': screen,
    'reference': reference,
    'is_read': 0,
    'creation': DateTime.now().toIso8601String().substring(0, 16),
  });

  num get _balance => _wallet.fold<num>(0, (a, e) => a + (e['amount'] as num));

  Json _walletView() => {
    'balance': _balance,
    'most_percent': 50,
    'entries': _wallet,
    'code': 'DEMO2345',
    'friend_gets': 50,
    'you_get': 100,
    'can_use_code': !_usedCode && _orders.isEmpty,
    'app_link': '',
  };

  Json _doctor() {
    final taken = {for (final c in _consultations.where((c) => c['status'] == 'Booked')) c['starts_on']};
    return {
      ..._data!['doctor'] as Json,
      'slots': [
        for (var day = 1; day <= 5; day++)
          for (final time in const ['10:00:00', '10:30:00', '11:00:00', '11:30:00', '12:00:00'])
            if (!taken.contains('${_date(day)} $time')) '${_date(day)} $time',
      ],
    };
  }

  /// The pretend doctor writes a prescription soon after booking.
  Json _consult(Json c) {
    if (c['status'] == 'Booked' && DateTime.now().difference(c['placed'] as DateTime).inSeconds > 15) {
      final id = 'RX-${_next++}';
      c.addAll({
        'status': 'Completed',
        'video_url': '',
        'diagnosis': 'Type 2 diabetes (sample)',
        'advice': 'Walk for 30 minutes a day. This is a demo and not medical advice.',
        'medicines': [
          {'medicine': 'Metformin 500 mg SR', 'dosage': '1-0-1 after food', 'days': 30, 'note': ''},
        ],
        'prescription': id,
      });
      _prescriptions.insert(0, {
        'name': id,
        'patient_name': c['patient_name'],
        'status': 'Uploaded',
        'date': _date(),
        'valid_till': null,
        'reason': '',
        'pages': <String>[],
        'consultation': c['name'],
      });
      _notify(
        'Your prescription is ready',
        'Open the consultation for the doctor\'s advice.',
        'consultation',
        c['name'] as String,
      );
    }
    return c;
  }

  void _refund(Json o, num amount, {bool done = true}) {
    (o['refunds'] as List).add({'amount': amount, 'done': done});
    if (done) {
      _notify('Refund of ₹$amount sent', 'Banks usually take a few days to show it.', 'order', o['name'] as String);
    }
  }

  /// Pretend staff approve, ship and deliver, a few seconds apart, each time the order is opened.
  Json _advance(Json o) {
    final seconds = DateTime.now().difference(o['placed'] as DateTime).inSeconds;
    if (o['status'] == 'Confirmed' && seconds > 25) {
      o['status'] = 'Shipped';
      o['can_cancel'] = false;
      o['shipments'] = [
        {
          'courier': 'Demo Courier',
          'awb': 'DEMO123456',
          'url': '',
          'status': 'In transit',
          'events': [
            {'time': DateTime.now().toIso8601String().substring(0, 16), 'status': 'Picked up', 'location': 'Bengaluru'},
          ],
        },
      ];
      _notify('Your order is on its way', '', 'order', o['name'] as String);
    } else if (o['status'] == 'Shipped' && seconds > 40) {
      o['status'] = 'Delivered';
      ((o['shipments'] as List).first as Json)['status'] = 'Delivered';
      o['return_until'] = _date(15);
      o['returnable'] = {for (final l in o['lines'] as List) l['item_code'] as String: l['qty']};
      _notify('Order delivered', 'Thank you for ordering with us.', 'order', o['name'] as String);
    }
    if (o['status'] == 'In review' && seconds > 12) {
      o['status'] = 'Confirmed';
      _notify('Order confirmed', 'We are packing your order.', 'order', o['name'] as String);
      for (final p in _prescriptions.where((p) => p['name'] == o['prescription'])) {
        p['status'] = 'Approved';
        p['valid_till'] = _date(180);
      }
    }
    return o;
  }

  @override
  Future<dynamic> post(String method, [Json body = const {}]) async {
    await _load();
    switch (method) {
      case 'account.request_otp':
        if (!RegExp(r'^[6-9]\d{9}$').hasMatch(body['mobile'] as String)) {
          throw ApiException('Enter a valid 10-digit mobile number.');
        }
        return {'sent': true, 'test_code': '123456'};
      case 'account.verify_otp':
        if (body['code'] != '123456') throw ApiException('That code is wrong or has expired.');
        _me = {'name': '', 'mobile': body['mobile'], 'email': ''};
        return {'token': 'demo', 'is_new': true};
      case 'account.update_profile':
        return _me = {..._me, 'name': body['name'], 'email': body['email'] ?? ''};
      case 'account.logout' || 'account.delete_account':
        _me = {'name': '', 'mobile': '', 'email': ''};
        return null;
      case 'account.read_notifications':
        for (final m in _messages) {
          m['is_read'] = 1;
        }
        return null;
      case 'account.use_referral':
        if ((body['code'] as String).trim().length != 8 || _usedCode) {
          throw ApiException('That referral code is not valid.');
        }
        _usedCode = true;
        _wallet.insert(0, {'amount': 50, 'text': 'Referral Welcome', 'order': '', 'date': _date()});
        return _walletView();
      case 'consultation.book':
        final d = _data!['doctor'] as Json;
        final c = <String, dynamic>{
          'name': 'CON-${_next++}',
          'placed': DateTime.now(),
          'doctor_name': d['doctor_name'],
          'registration_no': d['registration_no'],
          'qualification': d['qualification'],
          'starts_on': body['starts_on'],
          'status': 'Booked',
          'patient_name': body['patient_name'],
          'symptoms': body['symptoms'],
          'video_url': '',
          'diagnosis': '',
          'advice': '',
          'medicines': <Json>[],
          'prescription': '',
        };
        _consultations.insert(0, c);
        _notify('Consultation booked', '', 'consultation', c['name'] as String);
        return c;
      case 'consultation.cancel':
        return _consultations.firstWhere((c) => c['name'] == body['name'])
          ..['status'] = 'Cancelled'
          ..['video_url'] = '';
      case 'order.start_payment':
        final o = _orders.firstWhere((o) => o['name'] == body['name']);
        return {'gateway': 'Test', 'amount': (o['total'] as num) * 100, 'order': o['name']};
      case 'order.confirm_payment':
        final o = _orders.firstWhere((o) => o['name'] == body['name']);
        final review = o['prescription'] != null;
        o.addAll({
          'status': review ? 'In review' : 'Confirmed',
          'payment_status': 'Paid',
          'can_pay': false,
          'placed': DateTime.now(),
        });
        if (!review) _notify('Order confirmed', 'We are packing your order.', 'order', o['name'] as String);
        return o;
      case 'order.set_refill':
        return _orders.firstWhere((o) => o['name'] == body['name'])..['refill_days'] = body['every_days'];
      case 'order.request_return':
        final o = _orders.firstWhere((o) => o['name'] == body['name']);
        if (o['payment_status'] != 'Paid' && !(body['upi_id'] as String).contains('@')) {
          throw ApiException('Enter the UPI ID that should get the refund, such as name@bank.');
        }
        (body['items'] as Map).forEach((code, n) {
          final left = o['returnable'] as Json;
          left[code as String] = (left[code] as num) - (n as num);
          if (left[code] == 0) left.remove(code);
        });
        (o['returns'] as List).add({'status': 'Requested', 'staff_note': ''});
        return o;
      case 'account.save_address':
        _addresses.removeWhere((a) => a['name'] == body['name']);
        final a = {...body, 'name': 'A${_next++}'};
        _addresses.insert(0, a);
        return a;
      case 'account.delete_address':
        _addresses.removeWhere((a) => a['name'] == body['name']);
        return null;
      case 'order.quote':
        return _quote(body, body['pincode'] as String?);
      case 'order.place':
        final address = _addresses.firstWhere((a) => a['name'] == body['address']);
        final q = _quote(body, address['pincode'] as String);
        final online = body['payment_method'] == 'Online';
        if (q['rx_required'] as bool && body['prescription'] == null) {
          throw ApiException('Add a prescription for the medicines that need one.');
        }
        final o = <String, dynamic>{
          'name': 'DEMO-${_next++}'.padRight(6),
          'placed': DateTime.now(),
          'date': _date(),
          'status': online
              ? 'Payment pending'
              : q['rx_required'] as bool
              ? 'In review'
              : 'Confirmed',
          'can_pay': online,
          'payment_status': online ? 'Awaiting' : '',
          'coupon_discount': q['coupon_discount'],
          'wallet_used': q['wallet_used'],
          'shipments': <Json>[],
          'returnable': <String, dynamic>{},
          'return_until': '',
          'returns': <Json>[],
          'refunds': <Json>[],
          'refill_days': 0,
          'delivery_by': q['delivery_by'],
          'patient_name': body['patient_name'],
          'payment_method': body['payment_method'],
          'prescription': body['prescription'],
          'reason': '',
          'address': '${address['address_line1']}\n${address['city']} ${address['pincode']}',
          'delivery_fee': q['delivery_fee'],
          'total': q['total'],
          'can_cancel': true,
          'lines': q['lines'],
        };
        if ((q['wallet_used'] as num) > 0) {
          _wallet.insert(0, {
            'amount': -(q['wallet_used'] as num),
            'text': 'Used on Order',
            'order': o['name'],
            'date': _date(),
          });
        }
        _orders.insert(0, o);
        return o;
      case 'order.cancel':
        final o = _orders.firstWhere((o) => o['name'] == body['name']);
        o.addAll({'status': 'Cancelled', 'can_cancel': false, 'can_pay': false});
        if (o['payment_status'] == 'Paid') {
          o['payment_status'] = 'Refunded';
          _refund(o, o['total'] as num);
        }
        if ((o['wallet_used'] as num) > 0) {
          _wallet.insert(0, {
            'amount': o['wallet_used'],
            'text': 'Returned from Order',
            'order': o['name'],
            'date': _date(),
          });
        }
        return o;
    }
    throw ApiException('Not available in the demo.');
  }

  Json _quote(Json body, String? pincode) {
    final items = body['items'] as List;
    final lines = [
      for (final i in items.cast<Json>().where((i) => (_data!['products'] as Json).containsKey(i['item_code'])))
        () {
          final d = _find(i['item_code'] as String);
          final p = d['product'] as Json;
          final subs = d['substitutes'] as List;
          return {
            ...p,
            'qty': i['qty'],
            'amount': (p['price'] as num) * (i['qty'] as int),
            'problem': '',
            'best_substitute': subs.isEmpty ? null : subs.first,
          };
        }(),
    ];
    num sum(num Function(Json) f) => lines.fold<num>(0, (a, l) => a + f(l));
    final subtotal = sum((l) => l['amount'] as num);
    final mrp = sum((l) => (l['mrp'] as num) * (l['qty'] as int));
    final fee = lines.isEmpty || subtotal >= 499 ? 0 : 49;
    final code = (body['coupon'] ?? '') as String;
    num off = 0;
    var error = '';
    if (code == 'WELCOME100' && subtotal < 299) {
      error = 'Add ₹${299 - subtotal} more to use this coupon.';
    } else if (code == 'WELCOME100' && _orders.any((o) => o['status'] != 'Cancelled')) {
      error = 'This coupon is for your first order only.';
    } else if (code == 'WELCOME100') {
      off = 100;
    } else if (code == 'SAVE10') {
      off = (subtotal * 10).round() / 100;
      if (off > 75) off = 75;
    } else if (code != '') {
      error = 'This coupon is not valid.';
    }
    final most = ((subtotal - off) * 50).round() / 100;
    final wallet = body['use_wallet'] == true ? (_balance < most ? _balance : most) : 0;
    return {
      'coupon': off > 0 ? code : '',
      'coupon_discount': off,
      'coupon_error': error,
      'wallet_balance': _balance,
      'wallet_used': wallet,
      'online_available': pincode != null,
      'lines': lines,
      'mrp_total': mrp,
      'subtotal': subtotal,
      'savings': mrp - subtotal,
      'delivery_fee': fee,
      'total': subtotal - off - wallet + fee,
      'rx_required': lines.any((l) => l['rx_required'] as bool),
      'delivery_by': pincode == null ? null : _date(2),
      'cod_available': pincode != null,
      'problems': <String>[],
    };
  }

  @override
  Future<dynamic> upload(String method, Map<String, String> fields, List<UploadFile> files) async {
    final id = 'RX-${_next++}';
    for (final (n, f) in files.indexed) {
      _pages['$id/${n + 1}'] = f.bytes;
    }
    final rx = <String, dynamic>{
      'name': id,
      'patient_name': fields['patient_name'],
      'status': 'Uploaded',
      'date': _date(),
      'valid_till': null,
      'reason': '',
      'pages': [for (final f in files) f.name.toLowerCase().endsWith('.pdf') ? 'pdf' : 'jpg'],
    };
    _prescriptions.insert(0, rx);
    return rx;
  }

  @override
  Future<Uint8List> bytes(String method, Map<String, String> query) async =>
      _pages['${query['name']}/${query['number']}']!;

  @override
  String? imageUrl(String? path) => null;
}
