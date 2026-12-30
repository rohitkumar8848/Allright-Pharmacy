import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

import 'api.dart';
import 'config.dart';
import 'state.dart';
import 'widgets.dart';

/// Takes the payment for an order. True once the server has verified it.
Future<bool> pay(BuildContext context, String order) async {
  final api = context.read<Api>();
  final start = await attempt(context, () => api.post('order.start_payment', {'name': order})) as Json?;
  if (start == null || !context.mounted) return false;
  final (String, String)? proof;
  if (start['gateway'] == 'Razorpay') {
    proof = await _razorpay(context.read<Session>(), start);
  } else {
    proof = await _pretend(context, start);
  }
  if (!context.mounted) return false;
  if (proof == null) {
    toast(context, 'The payment was not completed. You can pay from the order for 30 minutes.');
    return false;
  }
  final (paymentId, signature) = proof;
  final done = await attempt(
    context,
    () => api.post('order.confirm_payment', {'name': order, 'payment_id': paymentId, 'signature': signature}),
  );
  return done != null;
}

Future<(String, String)?> _razorpay(Session session, Json start) async {
  final done = Completer<(String, String)?>();
  void finish((String, String)? v) {
    if (!done.isCompleted) done.complete(v);
  }

  final razorpay = Razorpay()
    ..on(Razorpay.EVENT_PAYMENT_SUCCESS, (PaymentSuccessResponse r) => finish((r.paymentId ?? '', r.signature ?? '')))
    ..on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse _) => finish(null));
  try {
    razorpay.open({
      'key': start['key'],
      'order_id': start['gateway_order'],
      'amount': start['amount'],
      'currency': 'INR',
      'name': start['store_name'],
      'description': 'Order ${start['order']}',
      'prefill': {'contact': '+91${session.mobile}', 'email': session.email},
      'theme': {'color': '#${(Config.brand.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}'},
    });
    return await done.future;
  } finally {
    razorpay.clear();
  }
}

/// Test sites and the demo have no real gateway.
Future<(String, String)?> _pretend(BuildContext context, Json start) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Test payment of ${rupees((start['amount'] as num) / 100)}', style: Theme.of(c).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text('No money is taken. The real app opens Razorpay here.', textAlign: TextAlign.center),
            const SizedBox(height: 20),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Payment succeeds'),
            ),
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Payment fails')),
          ],
        ),
      ),
    ),
  );
  return ok == true ? ('test_${DateTime.now().microsecondsSinceEpoch}', 'test') : null;
}
