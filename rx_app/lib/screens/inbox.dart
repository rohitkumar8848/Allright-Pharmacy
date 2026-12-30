import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../widgets.dart';
import 'consultations.dart';
import 'orders.dart';

/// Opens what a message is about.
void openMessage(NavigatorState? navigator, Json m) {
  final reference = (m['reference'] ?? '') as String;
  if (navigator == null || reference.isEmpty) return;
  final Widget? screen = switch (m['screen']) {
    'order' => OrderScreen(id: reference),
    'consultation' => ConsultationScreen(id: reference),
    _ => null,
  };
  if (screen != null) navigator.push(MaterialPageRoute<void>(builder: (_) => screen));
}

class InboxScreen extends StatelessWidget {
  const InboxScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = context.read<Api>();
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: Loader<List<Json>>(
        load: () async {
          final list = (await api.get('account.notifications') as List).cast<Json>();
          await api.post('account.read_notifications');
          return list;
        },
        builder: (context, list, _) => list.isEmpty
            ? const Notice(
                icon: Icons.notifications_none,
                title: 'Nothing yet',
                body: 'Updates about orders, refunds and consultations show up here.',
              )
            : ListView.separated(
                itemCount: list.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final m = list[i];
                  final isNew = !(m['is_read'] == 1 || m['is_read'] == true);
                  return ListTile(
                    leading: Badge(
                      isLabelVisible: isNew,
                      child: Icon(m['screen'] == 'consultation' ? Icons.videocam_outlined : Icons.inventory_2_outlined),
                    ),
                    title: Text(
                      m['title'] as String,
                      style: TextStyle(fontWeight: isNew ? FontWeight.w700 : FontWeight.w400),
                    ),
                    subtitle: Text(
                      [if (m['body'] != '') m['body'] as String, prettyTime(m['creation'] as String)].join('\n'),
                    ),
                    onTap: () => openMessage(Navigator.of(context), m),
                  );
                },
              ),
      ),
    );
  }
}
