import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../state.dart';
import '../widgets.dart';

/// Pops with true once the customer is signed in.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _mobile = TextEditingController(), _code = TextEditingController();
  bool _sent = false;
  String? _testCode;

  @override
  void dispose() {
    _mobile.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final r = await attempt(context, () => context.read<Api>().post('account.request_otp', {'mobile': _mobile.text}));
    if (r == null || !mounted) return;
    setState(() {
      _sent = true;
      _testCode = (r as Json)['test_code'] as String?;
      _code.clear();
    });
  }

  Future<void> _verify() async {
    final ok = await attempt(context, () async {
      await context.read<Session>().signIn(_mobile.text, _code.text);
      return true;
    });
    if (ok == true && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            _sent ? 'Enter the code' : 'What is your mobile number?',
            style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(_sent ? 'We sent a 6-digit code to +91 ${_mobile.text}.' : 'We will text you a code to sign in.'),
          const SizedBox(height: 24),
          if (!_sent)
            TextField(
              key: const Key('mobile'),
              controller: _mobile,
              autofocus: true,
              keyboardType: TextInputType.phone,
              autofillHints: const [AutofillHints.telephoneNumberNational],
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
              decoration: const InputDecoration(labelText: 'Mobile number', prefixText: '+91 '),
            )
          else
            TextField(
              key: const Key('code'),
              controller: _code,
              autofocus: true,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              decoration: InputDecoration(
                labelText: '6-digit code',
                helperText: _testCode == null ? null : 'Test mode, your code is $_testCode',
              ),
            ),
          const SizedBox(height: 24),
          BusyButton(key: ValueKey(_sent), label: _sent ? 'Sign in' : 'Send code', onPressed: _sent ? _verify : _send),
          if (_sent) ...[
            const SizedBox(height: 8),
            TextButton(onPressed: _send, child: const Text('Send a new code')),
            TextButton(onPressed: () => setState(() => _sent = false), child: const Text('Change the number')),
          ],
        ],
      ),
    );
  }
}
