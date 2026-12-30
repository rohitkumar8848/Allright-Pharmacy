import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../config.dart';
import '../models.dart';
import '../state.dart';
import '../widgets.dart';
import 'checkout.dart';

class CartScreen extends StatelessWidget {
  const CartScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<Cart>();
    final q = cart.quote;
    final blocked = q == null || cart.loading || cart.error != null || q.problems.isNotEmpty || q.lines.isEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('Cart')),
      body: cart.items.isEmpty
          ? Notice(
              icon: Icons.shopping_bag_outlined,
              title: 'Your cart is empty',
              action: 'Find a medicine',
              onAction: () => Navigator.pop(context),
            )
          : cart.error != null
          ? Notice(icon: Icons.cloud_off, title: cart.error!, action: 'Try again', onAction: cart.refresh)
          : q == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                if (q.problems.isNotEmpty) Problems(q.problems),
                for (final l in q.lines) _CartRow(l),
                if (q.lines.length < cart.items.length)
                  TextButton(onPressed: () => cart.clear(), child: const Text('Empty the cart')),
                const _Offers(),
                Bill(q),
              ],
            ),
      bottomNavigationBar: cart.items.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton(
                  onPressed: blocked
                      ? null
                      : () async {
                          if (await ensureSignedIn(context) && context.mounted) {
                            await open<void>(context, const CheckoutScreen());
                          }
                        },
                  child: Text(q == null ? 'Checkout' : 'Checkout  ·  ${rupees(q.total)}'),
                ),
              ),
            ),
    );
  }
}

class Problems extends StatelessWidget {
  const Problems(this.problems, {super.key});
  final List<String> problems;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.errorContainer, borderRadius: BorderRadius.circular(12)),
      child: Text(problems.join('\n'), style: TextStyle(color: c.onErrorContainer)),
    );
  }
}

class _CartRow extends StatelessWidget {
  const _CartRow(this.l);
  final CartLine l;

  @override
  Widget build(BuildContext context) {
    final best = l.best;
    final packs = best?.packsToReplace(l.product, l.qty) ?? 0;
    // A bigger pack can cost more in total even when each tablet is cheaper.
    final saved = best == null ? 0 : l.amount - best.price * packs;
    return Column(
      children: [
        ProductTile(l.product),
        if (best != null && saved > 0)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
            decoration: BoxDecoration(color: Config.savingTint, borderRadius: BorderRadius.circular(12)),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '$packs × ${best.name} has the same salt and saves ${rupees(saved)}',
                    style: const TextStyle(color: Config.saving, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(onPressed: () => context.read<Cart>().swap(l.product, best), child: const Text('Switch')),
              ],
            ),
          ),
        const Divider(height: 1),
      ],
    );
  }
}

class _Offers extends StatelessWidget {
  const _Offers();

  Future<void> _choose(BuildContext context) async {
    final code = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _CouponSheet(),
    );
    if (code != null && context.mounted) await context.read<Cart>().setCoupon(code);
  }

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<Cart>();
    final q = cart.quote!;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.sell_outlined, color: Config.saving),
          title: Text(cart.coupon.isEmpty ? 'Use a coupon' : cart.coupon),
          subtitle: q.couponError.isNotEmpty
              ? Text(q.couponError, style: TextStyle(color: Theme.of(context).colorScheme.error))
              : q.couponDiscount > 0
              ? Text('You save ${rupees(q.couponDiscount)}')
              : null,
          trailing: cart.coupon.isEmpty
              ? const Icon(Icons.chevron_right)
              : IconButton(
                  tooltip: 'Remove coupon',
                  icon: const Icon(Icons.close),
                  onPressed: () => cart.setCoupon(''),
                ),
          onTap: () => _choose(context),
        ),
        if (q.walletBalance > 0)
          SwitchListTile(
            secondary: const Icon(Icons.account_balance_wallet_outlined, color: Config.saving),
            title: const Text('Use wallet credit'),
            subtitle: Text('You have ${rupees(q.walletBalance)}'),
            value: cart.useWallet,
            onChanged: cart.setUseWallet,
          ),
        const Divider(height: 1),
      ],
    );
  }
}

class _CouponSheet extends StatefulWidget {
  const _CouponSheet();
  @override
  State<_CouponSheet> createState() => _CouponSheetState();
}

class _CouponSheetState extends State<_CouponSheet> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
    child: SizedBox(
      height: 380,
      child: Column(
        children: [
          TextField(
            key: const Key('coupon'),
            controller: _code,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: 'Coupon code',
              suffixIcon: TextButton(onPressed: () => Navigator.pop(context, _code.text), child: const Text('Apply')),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Loader<List<Json>>(
              load: () async => (await context.read<Api>().get('order.coupons') as List).cast<Json>(),
              builder: (context, list, _) => ListView(
                children: [
                  for (final c in list)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(c['code'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text((c['description'] ?? '') as String),
                      trailing: const Icon(Icons.add),
                      onTap: () => Navigator.pop(context, c['code'] as String),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class Bill extends StatelessWidget {
  const Bill(this.q, {super.key});
  final Quote q;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      children: [
        _row('Total MRP', rupees(q.mrpTotal)),
        if (q.savings > 0) _row('Discount on MRP', '− ${rupees(q.savings)}', color: Config.saving),
        if (q.couponDiscount > 0) _row('Coupon ${q.coupon}', '− ${rupees(q.couponDiscount)}', color: Config.saving),
        if (q.walletUsed > 0) _row('Wallet credit', '− ${rupees(q.walletUsed)}', color: Config.saving),
        _row('Delivery', q.deliveryFee == 0 ? 'Free' : rupees(q.deliveryFee)),
        const Divider(height: 24),
        _row('To pay', rupees(q.total), bold: true),
      ],
    ),
  );

  Widget _row(String a, String b, {bool bold = false, Color? color}) {
    final s = TextStyle(fontWeight: bold ? FontWeight.w700 : null, fontSize: bold ? 17 : 15, color: color);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(a, style: s)),
          Text(b, style: s),
        ],
      ),
    );
  }
}
