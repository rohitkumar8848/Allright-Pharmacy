import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../config.dart';
import '../models.dart';
import '../state.dart';
import '../widgets.dart';
import 'consultations.dart';
import 'inbox.dart';
import 'prescriptions.dart';
import 'search.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = context.read<Api>();
    final signedIn = context.select<Session, bool>((s) => s.signedIn);
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          Config.appName,
          style: TextStyle(fontWeight: FontWeight.w800, color: Config.brand),
        ),
        actions: [
          IconButton(
            tooltip: 'Notifications',
            onPressed: () async {
              if (await ensureSignedIn(context) && context.mounted) await open<void>(context, const InboxScreen());
            },
            icon: const Icon(Icons.notifications_outlined),
          ),
          const CartButton(),
        ],
      ),
      body: Loader<Json>(
        key: ValueKey(signedIn),
        load: () async => await api.get('store.home') as Json,
        builder: (context, home, _) {
          final store = home['store'] as Json;
          final again = products(home['buy_again']);
          final featured = products(home['featured']);
          return ListView(
            children: [
              if (Config.isDemo)
                const ColoredBox(
                  color: Config.savingTint,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    child: Text(
                      'Demo with sample medicines. No order is real.',
                      style: TextStyle(color: Config.saving, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(
                  'Same medicine,\nlower price.',
                  style: Theme.of(context).textTheme.headlineMedium
                      ?.copyWith(fontWeight: FontWeight.w800, height: 1.15),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: TextField(
                  readOnly: true,
                  onTap: () => open<void>(context, const SearchScreen()),
                  decoration: const InputDecoration(
                    hintText: 'Search a medicine or its salt',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Material(
                  color: Config.brand,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    leading: const Icon(Icons.document_scanner_outlined, color: Colors.white, size: 32),
                    title: const Text(
                      'Upload a prescription',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                    ),
                    subtitle: const Text(
                      'A pharmacist checks it before we pack your order',
                      style: TextStyle(color: Colors.white),
                    ),
                    onTap: () async {
                      final rx = await uploadPrescription(context);
                      if (rx != null && context.mounted) {
                        toast(context, 'Prescription saved. Add your medicines and pick it at checkout.');
                      }
                    },
                  ),
                ),
              ),
              if ((home['unread'] as int) > 0)
                ListTile(
                  leading: const Badge(child: Icon(Icons.notifications_outlined)),
                  title: Text(
                    '${home['unread']} new ${home['unread'] == 1 ? 'message' : 'messages'} about your orders',
                  ),
                  onTap: () => open<void>(context, const InboxScreen()),
                ),
              if (store['consultations'] as bool)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Card.outlined(
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      leading: const Icon(Icons.videocam_outlined, color: Config.brand, size: 32),
                      title: const Text('No prescription?', style: TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: const Text('Book a free video consultation with a doctor'),
                      onTap: () => open<void>(context, const DoctorsScreen()),
                    ),
                  ),
                ),
              if (again.isNotEmpty) ...[const SectionTitle('Buy again'), for (final p in again) ProductTile(p)],
              const SectionTitle('Shop by need'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final c in (home['categories'] as List).cast<String>())
                      ActionChip(
                        label: Text(c),
                        onPressed: () => open<void>(context, SearchScreen(category: c)),
                      ),
                  ],
                ),
              ),
              if (featured.isNotEmpty) ...[
                const SectionTitle('No prescription needed'),
                for (final p in featured) ProductTile(p),
              ],
              _StoreFooter(store),
            ],
          );
        },
      ),
    );
  }
}

class _StoreFooter extends StatelessWidget {
  const _StoreFooter(this.store);
  final Json store;
  @override
  Widget build(BuildContext context) {
    final lines = [
      if (store['licences'] != '') 'Drug licence: ${store['licences']}',
      if (store['pharmacist'] != '') 'Pharmacist: ${store['pharmacist']}',
    ];
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Text(
        lines.join('\n'),
        style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}
