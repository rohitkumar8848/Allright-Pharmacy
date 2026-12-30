import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'api.dart';
import 'config.dart';
import 'models.dart';
import 'screens/cart.dart';
import 'screens/login.dart';
import 'screens/product.dart';
import 'state.dart';

String rupees(num v) => '₹${v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2)}';

String prettyDate(String iso) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final d = DateTime.parse(iso);
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}

/// "30 Dec, 10:30 AM" from the server's local time.
String prettyTime(String iso) {
  final d = DateTime.parse(iso);
  final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final date = prettyDate(iso);
  return '${date.substring(0, date.length - 5)}, $hour:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
}

Future<T?> open<T>(BuildContext context, Widget screen) =>
    Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => screen));

void toast(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

/// Runs a request and shows its error. Returns null when it failed.
Future<T?> attempt<T>(BuildContext context, Future<T> Function() run) async {
  try {
    return await run();
  } on ApiException catch (e) {
    if (!context.mounted) return null;
    if (e.signedOut) await context.read<Session>().forget();
    if (context.mounted) toast(context, e.message);
    return null;
  }
}

/// True once the customer is signed in, asking them first if needed.
Future<bool> ensureSignedIn(BuildContext context) async =>
    context.read<Session>().signedIn || (await open<bool>(context, const LoginScreen()) ?? false);

Future<bool> confirm(BuildContext context, String title, String body, String action) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Go back')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

/// Loads something and handles the waiting, failed and refresh states.
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder});
  final Future<T> Function() load;
  final Widget Function(BuildContext, T, Future<void> Function() reload) builder;
  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  T? _value;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final v = await widget.load();
      if (mounted) {
        setState(() {
          _value = v;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.signedOut) await context.read<Session>().forget();
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _retry() {
    setState(() => _error = null);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final v = _value;
    if (_error != null) {
      return Notice(icon: Icons.cloud_off, title: _error!, action: 'Try again', onAction: _retry);
    }
    if (v == null) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(onRefresh: _load, child: widget.builder(context, v, _load));
  }
}

class Notice extends StatelessWidget {
  const Notice({super.key, required this.icon, required this.title, this.body, this.action, this.onAction});
  final IconData icon;
  final String title;
  final String? body, action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(32),
        child: Column(
          children: [
            Icon(icon, size: 48, color: t.colorScheme.outline),
            const SizedBox(height: 16),
            Text(title, style: t.textTheme.titleMedium, textAlign: TextAlign.center),
            if (body != null) ...[
              const SizedBox(height: 8),
              Text(
                body!,
                textAlign: TextAlign.center,
                style: TextStyle(color: t.colorScheme.onSurfaceVariant),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: 20),
              FilledButton(onPressed: onAction, child: Text(action!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// A button that shows progress and cannot be pressed twice.
class BusyButton extends StatefulWidget {
  const BusyButton({super.key, required this.label, required this.onPressed});
  final String label;
  final Future<void> Function()? onPressed;
  @override
  State<BusyButton> createState() => _BusyButtonState();
}

class _BusyButtonState extends State<BusyButton> {
  bool _busy = false;

  Future<void> _run() async {
    setState(() => _busy = true);
    try {
      await widget.onPressed!();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      onPressed: _busy || widget.onPressed == null ? null : _run,
      child: _busy
          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
          : Text(widget.label),
    ),
  );
}

class ChoiceTile extends StatelessWidget {
  const ChoiceTile({super.key, required this.title, this.subtitle, required this.selected, this.onTap});
  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: ListTile(
      enabled: onTap != null,
      onTap: onTap,
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
        color: onTap == null ? null : Config.brand,
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: subtitle == null ? null : Text(subtitle!),
    ),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
  );
}

class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, this.color = Config.brand, this.background});
  final String text;
  final Color color;
  final Color? background;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: background ?? color.withValues(alpha: .1), borderRadius: BorderRadius.circular(6)),
    child: Text(
      text,
      style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
    ),
  );
}

class CartButton extends StatelessWidget {
  const CartButton({super.key});
  @override
  Widget build(BuildContext context) {
    final count = context.watch<Cart>().count;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: IconButton(
        tooltip: 'Cart',
        onPressed: () => open<void>(context, const CartScreen()),
        icon: Badge(isLabelVisible: count > 0, label: Text('$count'), child: const Icon(Icons.shopping_bag_outlined)),
      ),
    );
  }
}

class QtyStepper extends StatelessWidget {
  const QtyStepper(this.product, {super.key});
  final Product product;

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<Cart>();
    final n = cart.qty(product.code);
    if (n == 0) {
      return OutlinedButton(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(72, 40),
          padding: const EdgeInsets.symmetric(horizontal: 16),
        ),
        onPressed: product.inStock ? () => cart.set(product.code, 1) : null,
        child: Text(product.inStock ? 'Add' : 'Sold out'),
      );
    }
    return Container(
      decoration: BoxDecoration(color: Config.brand, borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'One less',
            color: Colors.white,
            icon: const Icon(Icons.remove, size: 18),
            onPressed: () => cart.set(product.code, n - 1),
          ),
          Text(
            '$n',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
          ),
          IconButton(
            tooltip: 'One more',
            color: Colors.white,
            icon: const Icon(Icons.add, size: 18),
            onPressed: () => cart.set(product.code, n + 1),
          ),
        ],
      ),
    );
  }
}

class ProductImage extends StatelessWidget {
  const ProductImage(this.product, {super.key, this.size = 56});
  final Product product;
  final double size;

  @override
  Widget build(BuildContext context) {
    final url = context.read<Api>().imageUrl(product.image);
    final icon = Icon(
      switch (product.form) {
        'Tablet' || 'Capsule' => Icons.medication_outlined,
        'Cream' => Icons.sanitizer_outlined,
        'Syrup' || 'Drops' => Icons.medication_liquid_outlined,
        'Injection' => Icons.vaccines_outlined,
        _ => Icons.local_pharmacy_outlined,
      },
      color: Config.brand,
      size: size / 2,
    );
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: const Color(0xFFEAF4F0), borderRadius: BorderRadius.circular(12)),
      child: url == null ? icon : Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => icon),
    );
  }
}

class PriceText extends StatelessWidget {
  const PriceText(this.p, {super.key, this.large = false});
  final Product p;
  final bool large;
  @override
  Widget build(BuildContext context) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 6,
    children: [
      Text(
        rupees(p.price),
        style: TextStyle(fontWeight: FontWeight.w700, fontSize: large ? 24 : 16),
      ),
      if (p.discount > 0) ...[
        Text(
          'MRP ${rupees(p.mrp)}',
          style: TextStyle(
            decoration: TextDecoration.lineThrough,
            fontSize: large ? 14 : 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          '${p.discount}% off',
          style: TextStyle(color: Config.saving, fontWeight: FontWeight.w600, fontSize: large ? 14 : 12),
        ),
      ],
    ],
  );
}

class ProductTile extends StatelessWidget {
  const ProductTile(this.p, {super.key});
  final Product p;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant);
    return InkWell(
      onTap: () => open<void>(context, ProductScreen(code: p.code)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ProductImage(p),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                  if (p.composition.isNotEmpty) Text(p.composition, style: muted),
                  Text('${p.pack}${p.rxRequired ? '  ·  Rx' : ''}', style: muted),
                  const SizedBox(height: 4),
                  PriceText(p),
                ],
              ),
            ),
            const SizedBox(width: 8),
            QtyStepper(p),
          ],
        ),
      ),
    );
  }
}

/// Shown on tabs that need an account.
class SignInPrompt extends StatelessWidget {
  const SignInPrompt(this.body, {super.key});
  final String body;
  @override
  Widget build(BuildContext context) => Notice(
    icon: Icons.lock_outline,
    title: 'Sign in with your mobile number',
    body: body,
    action: 'Sign in',
    onAction: () => ensureSignedIn(context),
  );
}
