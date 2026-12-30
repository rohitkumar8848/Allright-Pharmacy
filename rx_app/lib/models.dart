import 'api.dart';

class Product {
  Product(Json j)
    : code = j['item_code'] as String,
      name = j['name'] as String,
      image = j['image'] as String?,
      manufacturer = j['manufacturer'] as String,
      composition = j['composition'] as String,
      form = j['form'] as String,
      pack = j['pack'] as String,
      units = (j['units'] as num).toDouble(),
      price = (j['price'] as num).toDouble(),
      mrp = (j['mrp'] as num).toDouble(),
      unitPrice = (j['unit_price'] as num).toDouble(),
      discount = (j['discount'] as num).toInt(),
      rxRequired = j['rx_required'] as bool,
      substitutable = j['substitutable'] as bool,
      inStock = j['in_stock'] as bool,
      saving = (j['saving'] as num?)?.toInt() ?? 0;

  final String code, name, manufacturer, composition, form, pack;
  final String? image;
  final double units, price, mrp, unitPrice;
  final int discount, saving;
  final bool rxRequired, substitutable, inStock;

  String get unitName => switch (form) {
    'Tablet' => 'tablet',
    'Capsule' => 'capsule',
    'Cream' || 'Powder' => 'g',
    'Syrup' || 'Drops' || 'Injection' => 'ml',
    _ => 'unit',
  };

  /// Packs of this product that hold at least as much as [qty] packs of [other].
  int packsToReplace(Product other, int qty) => (other.units * qty / units).ceil();
}

List<Product> products(dynamic list) => [for (final p in list as List) Product(p as Json)];

class CartLine {
  CartLine(Json j)
    : product = Product(j),
      qty = j['qty'] as int,
      amount = (j['amount'] as num).toDouble(),
      problem = j['problem'] as String,
      best = j['best_substitute'] == null ? null : Product(j['best_substitute'] as Json);
  final Product product;
  final int qty;
  final double amount;
  final String problem;
  final Product? best;
}

class Quote {
  Quote(Json j)
    : lines = [for (final l in j['lines'] as List) CartLine(l as Json)],
      mrpTotal = (j['mrp_total'] as num).toDouble(),
      subtotal = (j['subtotal'] as num).toDouble(),
      savings = (j['savings'] as num).toDouble(),
      deliveryFee = (j['delivery_fee'] as num).toDouble(),
      total = (j['total'] as num).toDouble(),
      rxRequired = j['rx_required'] as bool,
      deliveryBy = j['delivery_by'] as String?,
      codAvailable = j['cod_available'] as bool,
      onlineAvailable = j['online_available'] as bool,
      coupon = j['coupon'] as String,
      couponError = j['coupon_error'] as String,
      couponDiscount = (j['coupon_discount'] as num).toDouble(),
      walletBalance = (j['wallet_balance'] as num).toDouble(),
      walletUsed = (j['wallet_used'] as num).toDouble(),
      problems = (j['problems'] as List).cast<String>();
  final List<CartLine> lines;
  final double mrpTotal, subtotal, savings, deliveryFee, total, couponDiscount, walletBalance, walletUsed;
  final bool rxRequired, codAvailable, onlineAvailable;
  final String coupon, couponError;
  final String? deliveryBy;
  final List<String> problems;
}

class Address {
  Address(Json j)
    : id = j['name'] as String,
      title = j['address_title'] as String,
      line1 = j['address_line1'] as String,
      line2 = (j['address_line2'] ?? '') as String,
      city = j['city'] as String,
      state = (j['state'] ?? '') as String,
      pincode = (j['pincode'] ?? '') as String,
      phone = (j['phone'] ?? '') as String;
  final String id, title, line1, line2, city, state, pincode, phone;
  String get text => [line1, if (line2.isNotEmpty) line2, '$city, $state $pincode'].join('\n');
}

class Prescription {
  Prescription(Json j)
    : id = j['name'] as String,
      patient = j['patient_name'] as String,
      status = j['status'] as String,
      date = j['date'] as String,
      validTill = j['valid_till'] as String?,
      reason = j['reason'] as String,
      consultation = (j['consultation'] ?? '') as String,
      pages = (j['pages'] as List).cast<String>();
  final String consultation, id, patient, status, date, reason;
  final String? validTill;
  final List<String> pages;
  bool get usable => status == 'Uploaded' || status == 'Approved';
}

class Doctor {
  Doctor(Json j)
    : id = j['name'] as String,
      name = j['doctor_name'] as String,
      registration = j['registration_no'] as String,
      qualification = j['qualification'] as String,
      speciality = j['speciality'] as String,
      languages = j['languages'] as String,
      slots = (j['slots'] as List).cast<String>();
  final String id, name, registration, qualification, speciality, languages;
  final List<String> slots;
}
