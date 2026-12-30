import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../config.dart';
import '../pay.dart';
import '../state.dart';
import '../widgets.dart';
import 'returns.dart';

import 'package:url_launcher/url_launcher.dart';

import 'cart.dart';

String _label(String status) => status == 'In review' ? 'Pharmacist is checking' : status;

Color _color(BuildContext context, String status) => switch (status) {
  'In review' || 'Payment pending' => Config.saving,
  'Rejected' || 'Cancelled' => Theme.of(context).colorScheme.error,
  _ => Config.brand,
};

class OrdersScreen extends StatelessWidget {
  const OrdersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = context.read<Api>();
    final signedIn = context.select<Session, bool>((s) => s.signedIn);
    return Scaffold(
      appBar: AppBar(title: const Text('Orders')),
      body: !signedIn
          ? const SignInPrompt('Track orders and buy your regular medicines again.')
          : Loader<List<Json>>(
              load: () async => (await api.get('order.history') as List).cast<Json>(),
              builder: (context, list, reload) => list.isEmpty
                  ? const Notice(
                      icon: Icons.inventory_2_outlined,
                      title: 'No orders yet',
                      body: 'Your orders show up here.',
                    )
                  : ListView.separated(
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final o = list[i];
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          onTap: () async {
                            await open<void>(context, OrderScreen(id: o['name'] as String));
                            await reload();
                          },
                          title: Text(
                            (o['items'] as List).join(', '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Wrap(
                              spacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Tag(_label(o['status'] as String), color: _color(context, o['status'] as String)),
                                Text(prettyDate(o['date'] as String)),
                              ],
                            ),
                          ),
                          trailing: Text(rupees(o['total'] as num), style: Theme.of(context).textTheme.titleMedium),
                        );
                      },
                    ),
            ),
    );
  }
}

class OrderScreen extends StatelessWidget {
  const OrderScreen({super.key, required this.id, this.justPlaced = false});
  final String id;
  final bool justPlaced;

  @override
  Widget build(BuildContext context) {
    final api = context.read<Api>();
    return Scaffold(
      appBar: AppBar(title: Text(justPlaced ? 'Your order' : 'Order')),
      body: Loader<Json>(
        load: () async => await api.get('order.get', {'name': id}) as Json,
        builder: (context, o, reload) {
          final status = o['status'] as String;
          final lines = (o['lines'] as List).cast<Json>();
          final muted = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(id, style: muted),
              const SizedBox(height: 12),
              if (status == 'Cancelled' || status == 'Rejected')
                Notice(
                  icon: Icons.cancel_outlined,
                  title: status == 'Cancelled' ? 'This order was cancelled' : 'The pharmacist could not approve this',
                  body: o['reason'] as String,
                )
              else if (o['can_pay'] as bool) ...[
                Text('Pay to confirm this order', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 4),
                const Text('We keep it for 30 minutes after you place it.'),
                const SizedBox(height: 16),
                BusyButton(
                  label: 'Pay ${rupees(o['total'] as num)}',
                  onPressed: () async {
                    await pay(context, id);
                    await reload();
                  },
                ),
              ] else
                _Progress(status, rx: o['prescription'] != null, deliveryBy: o['delivery_by'] as String),
              for (final s in (o['shipments'] as List).cast<Json>()) _Tracking(s),
              for (final r in (o['returns'] as List).cast<Json>())
                _Info(Icons.assignment_return_outlined, switch (r['status']) {
                  'Requested' => 'Return requested. We will reply soon.',
                  'Approved' => 'Return approved. We will collect the parcel.',
                  'Received' => 'Return received.',
                  _ => 'Return not approved.',
                }, (r['staff_note'] ?? '') as String),
              for (final r in (o['refunds'] as List).cast<Json>())
                _Info(
                  Icons.currency_rupee,
                  'Refund of ${rupees(r['amount'] as num)} ${r['done'] as bool ? 'sent' : 'is being processed'}',
                  '',
                ),
              const Divider(height: 32),
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Expanded(child: Text('${l['qty']} × ${l['name']}')),
                      Text(rupees(l['amount'] as num)),
                    ],
                  ),
                ),
              for (final (label, key) in const [('Coupon', 'coupon_discount'), ('Wallet credit', 'wallet_used')])
                if ((o[key] as num) > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(child: Text(label)),
                        Text('− ${rupees(o[key] as num)}'),
                      ],
                    ),
                  ),
              if ((o['delivery_fee'] as num) > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      const Expanded(child: Text('Delivery')),
                      Text(rupees(o['delivery_fee'] as num)),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: DefaultTextStyle.merge(
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(switch (o['payment_status']) {
                          'Paid' => 'Paid online',
                          'Refunded' => 'Paid online, refunded',
                          'Awaiting' => 'To pay online',
                          _ => 'Cash on delivery',
                        }),
                      ),
                      Text(rupees(o['total'] as num)),
                    ],
                  ),
                ),
              ),
              const Divider(height: 32),
              Text('For ${o['patient_name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(o['address'] as String),
              const SizedBox(height: 24),
              OutlinedButton(
                onPressed: () async {
                  await context.read<Cart>().addAll({for (final l in lines) l['item_code'] as String: l['qty'] as int});
                  if (context.mounted) await open<void>(context, const CartScreen());
                },
                child: const Text('Buy these again'),
              ),
              if ((o['returnable'] as Json).isNotEmpty)
                TextButton(
                  onPressed: () async {
                    await open<void>(context, ReturnScreen(order: o));
                    await reload();
                  },
                  child: Text('Return something, until ${prettyDate(o['return_until'] as String)}'),
                ),
              if (const ['Confirmed', 'Shipped', 'Delivered'].contains(status))
                TextButton(
                  onPressed: () async {
                    await _refill(context, api, o);
                    await reload();
                  },
                  child: Text(
                    o['refill_days'] == 0 ? 'Remind me to refill' : 'Refill reminder every ${o['refill_days']} days',
                  ),
                ),
              if (o['can_cancel'] as bool)
                TextButton(
                  onPressed: () async {
                    if (!await confirm(
                      context,
                      'Cancel this order?',
                      o['payment_status'] == 'Paid'
                          ? 'We refund your payment to the way you paid.'
                          : 'You can order again at any time.',
                      'Cancel order',
                    )) {
                      return;
                    }
                    if (!context.mounted) return;
                    await attempt(context, () => api.post('order.cancel', {'name': id}));
                    await reload();
                  },
                  child: const Text('Cancel order'),
                ),
            ],
          );
        },
      ),
    );
  }
}

Future<void> _refill(BuildContext context, Api api, Json o) async {
  final days = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('We remind you. Nothing is ordered by itself.'),
          const SizedBox(height: 8),
          for (final n in const [15, 30, 60, 90, 0])
            ChoiceTile(
              title: n == 0 ? 'No reminder' : 'Every $n days',
              selected: o['refill_days'] == n,
              onTap: () => Navigator.pop(c, n),
            ),
        ],
      ),
    ),
  );
  if (days == null || !context.mounted) return;
  await attempt(context, () => api.post('order.set_refill', {'name': o['name'], 'every_days': days}));
}

class _Info extends StatelessWidget {
  const _Info(this.icon, this.title, this.body);
  final IconData icon;
  final String title, body;
  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon, color: Config.saving),
    title: Text(title),
    subtitle: body.isEmpty ? null : Text(body),
  );
}

class _Tracking extends StatelessWidget {
  const _Tracking(this.s);
  final Json s;

  @override
  Widget build(BuildContext context) {
    final events = (s['events'] as List).cast<Json>();
    return Card.outlined(
      margin: const EdgeInsets.only(top: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(s['courier'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                Tag(s['status'] as String),
              ],
            ),
            SelectableText('Tracking number ${s['awb']}'),
            for (final e in events)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '${prettyTime(e['time'] as String)}: ${e['status']}${e['location'] == '' ? '' : ', ${e['location']}'}',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            if (s['url'] != '')
              TextButton(
                onPressed: () => launchUrl(Uri.parse(s['url'] as String), mode: LaunchMode.externalApplication),
                child: const Text('Open the courier\'s page'),
              ),
          ],
        ),
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress(this.status, {required this.rx, required this.deliveryBy});
  final String status, deliveryBy;
  final bool rx;

  @override
  Widget build(BuildContext context) {
    final steps = [
      if (rx) ('In review', 'Pharmacist checks the prescription'),
      ('Confirmed', 'Confirmed and being packed'),
      ('Shipped', 'On its way'),
      ('Delivered', status == 'Delivered' ? 'Delivered' : 'Arrives by ${prettyDate(deliveryBy)}'),
    ];
    final at = steps.indexWhere((s) => s.$1 == status);
    return Column(
      children: [
        for (final (i, s) in steps.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Icon(
                  i < at || status == 'Delivered'
                      ? Icons.check_circle
                      : i == at
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: i <= at ? Config.brand : Theme.of(context).colorScheme.outline,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(s.$2, style: TextStyle(fontWeight: i == at ? FontWeight.w700 : FontWeight.w400)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
