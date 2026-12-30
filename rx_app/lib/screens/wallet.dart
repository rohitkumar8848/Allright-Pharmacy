import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../api.dart';
import '../config.dart';
import '../state.dart';
import '../widgets.dart';

Future<void> shareText(BuildContext context, String text) async {
  final home = await attempt(context, () => context.read<Api>().get('store.home')) as Json?;
  final link = (home?['store'] as Json?)?['app_link'] ?? '';
  await SharePlus.instance.share(ShareParams(text: [text, Config.appName, if (link != '') link].join('\n')));
}

class WalletScreen extends StatelessWidget {
  const WalletScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = context.read<Api>();
    return Scaffold(
      appBar: AppBar(title: const Text('Wallet and referrals')),
      body: Loader<Json>(
        load: () async => await api.get('account.wallet') as Json,
        builder: (context, w, reload) {
          final t = Theme.of(context).textTheme;
          final entries = (w['entries'] as List).cast<Json>();
          final code = w['code'] as String;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(rupees(w['balance'] as num), style: t.displaySmall?.copyWith(fontWeight: FontWeight.w800)),
              Text('Wallet credit. It can pay up to ${(w['most_percent'] as num).toInt()}% of an order.'),
              if (code.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 20),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: Config.savingTint, borderRadius: BorderRadius.circular(16)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Invite a friend', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text(
                        'They get ${rupees(w['friend_gets'] as num)} now. '
                        'You get ${rupees(w['you_get'] as num)} when their first order is delivered.',
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: SelectableText(
                              code,
                              style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: 2),
                            ),
                          ),
                          FilledButton.icon(
                            onPressed: () => shareText(
                              context,
                              'Use my code $code to get ${rupees(w['friend_gets'] as num)} credit for medicines.',
                            ),
                            icon: const Icon(Icons.share_outlined),
                            label: const Text('Share'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              if (w['can_use_code'] as bool) ...[const SizedBox(height: 20), _UseCode(reload)],
              if (entries.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text('History', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                for (final e in entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(e['text'] as String),
                    subtitle: Text(prettyDate(e['date'] as String)),
                    trailing: Text(
                      '${(e['amount'] as num) < 0 ? '−' : '+'} ${rupees((e['amount'] as num).abs())}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _UseCode extends StatefulWidget {
  const _UseCode(this.done);
  final Future<void> Function() done;
  @override
  State<_UseCode> createState() => _UseCodeState();
}

class _UseCodeState extends State<_UseCode> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final r = await attempt(context, () => context.read<Api>().post('account.use_referral', {'code': _code.text}));
    if (r == null || !mounted) return;
    toast(context, 'The credit is in your wallet.');
    await context.read<Cart>().refresh();
    await widget.done();
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: const Key('referral'),
    controller: _code,
    textCapitalization: TextCapitalization.characters,
    decoration: InputDecoration(
      labelText: 'Have a friend\'s code?',
      suffixIcon: TextButton(onPressed: _apply, child: const Text('Apply')),
    ),
  );
}
