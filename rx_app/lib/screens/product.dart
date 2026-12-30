import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../config.dart';
import '../models.dart';
import '../state.dart';
import '../widgets.dart';
import 'wallet.dart';

class ProductScreen extends StatelessWidget {
  const ProductScreen({super.key, required this.code});
  final String code;

  @override
  Widget build(BuildContext context) {
    final api = context.read<Api>();
    return Scaffold(
      appBar: AppBar(actions: const [CartButton()]),
      body: Loader<Json>(
        load: () async => await api.get('store.product', {'item_code': code}) as Json,
        builder: (context, data, _) {
          final p = Product(data['product'] as Json);
          final subs = products(data['substitutes']);
          final info = data['info'] as Json;
          final t = Theme.of(context);
          final muted = TextStyle(color: t.colorScheme.onSurfaceVariant);
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ProductImage(p, size: 88),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.name, style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                        if (p.composition.isNotEmpty) Text(p.composition),
                        Text('By ${p.manufacturer}', style: muted),
                        Text(p.pack, style: muted),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        PriceText(p, large: true),
                        Text('${rupees(p.unitPrice)} per ${p.unitName}, taxes included', style: muted),
                      ],
                    ),
                  ),
                  QtyStepper(p),
                ],
              ),
              if (p.rxRequired) ...[
                const SizedBox(height: 16),
                const _Line(Icons.description_outlined, 'Needs a prescription. You can add it at checkout.'),
              ],
              if (subs.isNotEmpty) _Compare(p, subs),
              if (!p.substitutable && p.composition.isNotEmpty) ...[
                const SizedBox(height: 16),
                const _Line(
                  Icons.info_outline,
                  'Small differences between brands can matter for this medicine. Ask your doctor before you switch.',
                ),
              ],
              for (final (key, title) in const [
                ('uses', 'What it is for'),
                ('how_to_use', 'How to take it'),
                ('side_effects', 'Common side effects'),
                ('warnings', 'Before you take it'),
              ])
                if ((info[key] ?? '') != '') ...[
                  const SizedBox(height: 20),
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(info[key] as String),
                ],
              const SizedBox(height: 24),
              OutlinedButton.icon(
                onPressed: () => shareText(context, '${p.name} (${p.composition}), ${p.pack}: ${rupees(p.price)}'),
                icon: const Icon(Icons.share_outlined),
                label: const Text('Share'),
              ),
              const SizedBox(height: 16),
              Text('This is general information. Follow your doctor\'s advice.', style: muted),
            ],
          );
        },
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 20, color: Config.brand),
      const SizedBox(width: 8),
      Expanded(child: Text(text)),
    ],
  );
}

/// The point of the app: the same salt in cheaper brands, compared by the price of one tablet.
class _Compare extends StatelessWidget {
  const _Compare(this.product, this.subs);
  final Product product;
  final List<Product> subs;

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<Cart>();
    final inCart = cart.qty(product.code) > 0;
    return Container(
      margin: const EdgeInsets.only(top: 20),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Config.savingTint, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Save ${subs.first.saving}% with the same salt',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Config.saving),
          ),
          const SizedBox(height: 2),
          Text('Same salt, strength and form. Price per ${product.unitName}:'),
          const SizedBox(height: 12),
          _bar(context, product, product.unitPrice, null),
          for (final s in subs.take(4))
            _bar(
              context,
              s,
              product.unitPrice,
              TextButton(
                onPressed: () async {
                  if (inCart) {
                    await cart.swap(product, s);
                  } else {
                    await cart.set(s.code, cart.qty(s.code) + 1);
                  }
                  if (context.mounted) toast(context, '${s.name} is in your cart');
                },
                child: Text(inCart ? 'Switch' : 'Add'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _bar(BuildContext context, Product p, double most, Widget? action) {
    final current = action == null;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: current ? null : () => open<void>(context, ProductScreen(code: p.code)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(p.name, style: TextStyle(fontWeight: current ? FontWeight.w400 : FontWeight.w700)),
                      ),
                      Text(rupees(p.unitPrice), style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: (p.unitPrice / most).clamp(0.02, 1),
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(4),
                    backgroundColor: Colors.white,
                    color: current ? const Color(0xFFB8A48F) : Config.brand,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    current ? 'This medicine' : '${p.manufacturer} · ${rupees(p.price)} for ${p.pack.toLowerCase()}',
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(width: 76, child: action),
        ],
      ),
    );
  }
}
