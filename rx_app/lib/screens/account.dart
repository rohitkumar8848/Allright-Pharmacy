import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../state.dart';
import '../widgets.dart';
import 'addresses.dart';
import 'consultations.dart';
import 'inbox.dart';
import 'wallet.dart';

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final api = context.read<Api>();
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: !s.signedIn
          ? const SignInPrompt('Save addresses and prescriptions for next time.')
          : ListView(
              children: [
                ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(s.name.isEmpty ? 'Add your name' : s.name),
                  subtitle: Text(['+91 ${s.mobile}', if (s.email.isNotEmpty) s.email].join('\n')),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => open<void>(context, const _ProfileScreen()),
                ),
                ListTile(
                  leading: const Icon(Icons.location_on_outlined),
                  title: const Text('Addresses'),
                  onTap: () => open<void>(context, const AddressesScreen()),
                ),
                ListTile(
                  leading: const Icon(Icons.account_balance_wallet_outlined),
                  title: const Text('Wallet and referrals'),
                  onTap: () => open<void>(context, const WalletScreen()),
                ),
                ListTile(
                  leading: const Icon(Icons.videocam_outlined),
                  title: const Text('Doctor consultations'),
                  onTap: () => open<void>(context, const ConsultationsScreen()),
                ),
                ListTile(
                  leading: const Icon(Icons.notifications_outlined),
                  title: const Text('Notifications'),
                  onTap: () => open<void>(context, const InboxScreen()),
                ),
                ListTile(
                  leading: const Icon(Icons.support_agent),
                  title: const Text('Get help'),
                  onTap: () => _help(context, api),
                ),
                const Divider(),
                ListTile(leading: const Icon(Icons.logout), title: const Text('Sign out'), onTap: s.signOut),
                ListTile(
                  leading: const Icon(Icons.delete_outline),
                  title: const Text('Delete account'),
                  onTap: () async {
                    final sure = await confirm(
                      context,
                      'Delete your account?',
                      'You will be signed out everywhere. The pharmacy keeps past orders and prescriptions for as long as the law requires.',
                      'Delete account',
                    );
                    if (sure && context.mounted) await attempt(context, s.deleteAccount);
                  },
                ),
              ],
            ),
    );
  }

  Future<void> _help(BuildContext context, Api api) async {
    final home = await attempt(context, () => api.get('store.home'));
    if (home == null || !context.mounted) return;
    final store = (home as Json)['store'] as Json;
    final phone = store['support_phone'] as String, email = store['support_email'] as String;
    if (phone.isEmpty && email.isEmpty) return toast(context, 'The pharmacy has not added its contact details yet.');
    await launchUrl(phone.isNotEmpty ? Uri(scheme: 'tel', path: phone) : Uri(scheme: 'mailto', path: email));
  }
}

class _ProfileScreen extends StatefulWidget {
  const _ProfileScreen();
  @override
  State<_ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<_ProfileScreen> {
  late final _name = TextEditingController(text: context.read<Session>().name);
  late final _email = TextEditingController(text: context.read<Session>().email);

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final ok = await attempt(context, () async {
      await context.read<Session>().saveProfile(_name.text.trim(), _email.text.trim());
      return true;
    });
    if (ok == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Your details')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Name'),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Email (optional)'),
        ),
        const SizedBox(height: 24),
        BusyButton(label: 'Save', onPressed: _save),
      ],
    ),
  );
}
