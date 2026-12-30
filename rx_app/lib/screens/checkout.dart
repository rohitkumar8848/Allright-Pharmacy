import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../config.dart';
import '../models.dart';
import '../pay.dart';
import '../state.dart';
import '../widgets.dart';
import 'addresses.dart';
import 'cart.dart';
import 'consultations.dart';
import 'orders.dart';
import 'prescriptions.dart';

class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key});
  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  // One id per checkout, so pressing again after a lost connection cannot place a second order.
  final _requestId = List.generate(32, (_) => Random.secure().nextInt(16).toRadixString(16)).join();
  late final _patient = TextEditingController(text: context.read<Session>().name);
  Address? _address;
  Prescription? _rx;
  bool _online = true;
  Quote? _quote;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _patient.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final api = context.read<Api>();
    try {
      if (_address == null) {
        final all = await api.get('account.addresses') as List;
        if (all.isNotEmpty) _address = Address(all.first as Json);
      }
      if (mounted) await _price();
    } on ApiException catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _price() async {
    final q = Quote(
      await context.read<Api>().post('order.quote', {...context.read<Cart>().request, 'pincode': ?_address?.pincode})
          as Json,
    );
    if (mounted) setState(() => _quote = q);
  }

  bool get _payOnline => _quote!.onlineAvailable && (_online || !_quote!.codAvailable);

  Future<void> _pickAddress() async {
    final a = await open<Address>(context, const AddressesScreen(pick: true));
    if (a == null || !mounted) return;
    setState(() => _address = a);
    await attempt(context, _price);
  }

  Future<void> _pickPrescription() async {
    final rx = await open<Prescription>(context, const PrescriptionsScreen(pick: true));
    if (rx != null && mounted) {
      setState(() {
        _rx = rx;
        if (_patient.text.trim().isEmpty) _patient.text = rx.patient;
      });
    }
  }

  Future<void> _place() async {
    if (_patient.text.trim().isEmpty) return toast(context, 'Enter the patient\'s name.');
    final placed = await attempt(
      context,
      () => context.read<Api>().post('order.place', {
        ...context.read<Cart>().request,
        'address': _address!.id,
        'patient_name': _patient.text.trim(),
        'expected_total': _quote!.total,
        'request_id': _requestId,
        'prescription': ?_rx?.id,
        'payment_method': _payOnline ? 'Online' : 'COD',
      }),
    );
    if (!mounted) return;
    if (placed == null) {
      await attempt(context, _price); // the price or stock may be what changed
      return;
    }
    final id = (placed as Json)['name'] as String;
    final navigator = Navigator.of(context);
    final online = _payOnline;
    await context.read<Cart>().clear();
    if (online && mounted) await pay(context, id); // if this fails, the order screen offers it again
    navigator.popUntil((r) => r.isFirst);
    await navigator.push(MaterialPageRoute<void>(builder: (_) => OrderScreen(id: id, justPlaced: true)));
  }

  @override
  Widget build(BuildContext context) {
    final q = _quote;
    if (_loading || _error != null || q == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Checkout')),
        body: _error == null
            ? const Center(child: CircularProgressIndicator())
            : Notice(icon: Icons.cloud_off, title: _error!, action: 'Try again', onAction: _start),
      );
    }
    final ready =
        _address != null &&
        q.problems.isEmpty &&
        (q.codAvailable || q.onlineAvailable) &&
        (!q.rxRequired || _rx != null);
    return Scaffold(
      appBar: AppBar(title: const Text('Checkout')),
      body: ListView(
        children: [
          if (q.problems.isNotEmpty) Problems(q.problems),
          _Step(
            icon: Icons.location_on_outlined,
            title: _address == null ? 'Add a delivery address' : 'Deliver to ${_address!.title}',
            body: _address?.text ?? 'We check if we deliver to your PIN code.',
            action: _address == null ? 'Add' : 'Change',
            done: _address != null,
            onTap: _pickAddress,
          ),
          if (q.rxRequired)
            _Step(
              icon: Icons.description_outlined,
              title: _rx == null ? 'Add your prescription' : 'Prescription for ${_rx!.patient}',
              body: _rx == null
                  ? 'Your order has medicines that need one.'
                  : 'A pharmacist checks it before we pack your order.',
              action: _rx == null ? 'Add' : 'Change',
              done: _rx != null,
              onTap: _pickPrescription,
            ),
          if (q.rxRequired && _rx == null)
            TextButton(
              onPressed: () => open<void>(context, const DoctorsScreen()),
              child: const Text('No prescription? Talk to a doctor for free'),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: TextField(
              key: const Key('patient'),
              controller: _patient,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Patient name',
                helperText: 'As written on the prescription',
              ),
            ),
          ),
          const SectionTitle('How do you want to pay?'),
          ChoiceTile(
            title: 'Pay online',
            subtitle: q.onlineAvailable ? 'UPI, card or net banking' : 'Not available right now',
            selected: _payOnline,
            onTap: q.onlineAvailable ? () => setState(() => _online = true) : null,
          ),
          ChoiceTile(
            title: 'Cash on delivery',
            subtitle: _address == null || q.codAvailable ? null : 'Not available for this address',
            selected: !_payOnline && q.codAvailable,
            onTap: q.codAvailable ? () => setState(() => _online = false) : null,
          ),
          if (q.deliveryBy != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text('Arrives by ${prettyDate(q.deliveryBy!)}.'),
            ),
          Bill(q),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: BusyButton(
            label: '${_payOnline ? 'Pay' : 'Place order'}  ·  ${rupees(q.total)}',
            onPressed: ready ? _place : null,
          ),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.icon,
    required this.title,
    required this.body,
    required this.done,
    this.action,
    this.onTap,
  });
  final IconData icon;
  final String title, body;
  final String? action;
  final bool done;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    leading: Icon(icon, color: done ? Config.brand : Config.saving),
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
    subtitle: Text(body),
    trailing: action == null ? null : TextButton(onPressed: onTap, child: Text(action!)),
    onTap: onTap,
  );
}
