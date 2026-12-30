import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../models.dart';
import '../state.dart';
import '../widgets.dart';

/// Lists addresses. With [pick] it pops with the one the customer taps.
class AddressesScreen extends StatelessWidget {
  const AddressesScreen({super.key, this.pick = false});
  final bool pick;

  @override
  Widget build(BuildContext context) {
    final api = context.read<Api>();
    return Scaffold(
      appBar: AppBar(title: const Text('Addresses')),
      body: Loader<List<Address>>(
        load: () async => [for (final a in await api.get('account.addresses') as List) Address(a as Json)],
        builder: (context, list, reload) {
          Future<void> edit([Address? a]) async {
            final saved = await open<Address>(context, AddressForm(address: a));
            if (saved == null || !context.mounted) return;
            if (pick) {
              Navigator.pop(context, saved);
            } else {
              await reload();
            }
          }

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              for (final a in list)
                Card.outlined(
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    onTap: pick ? () => Navigator.pop(context, a) : null,
                    title: Text(a.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('${a.text}\n${a.phone}'),
                    trailing: PopupMenuButton<String>(
                      onSelected: (v) async {
                        if (v == 'edit') return edit(a);
                        await attempt(context, () => api.post('account.delete_address', {'name': a.id}));
                        await reload();
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'edit', child: Text('Edit')),
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              FilledButton.icon(onPressed: edit, icon: const Icon(Icons.add), label: const Text('Add an address')),
            ],
          );
        },
      ),
    );
  }
}

const _states = [
  'Andaman and Nicobar Islands',
  'Andhra Pradesh',
  'Arunachal Pradesh',
  'Assam',
  'Bihar',
  'Chandigarh',
  'Chhattisgarh',
  'Dadra and Nagar Haveli and Daman and Diu',
  'Delhi',
  'Goa',
  'Gujarat',
  'Haryana',
  'Himachal Pradesh',
  'Jammu and Kashmir',
  'Jharkhand',
  'Karnataka',
  'Kerala',
  'Ladakh',
  'Lakshadweep Islands',
  'Madhya Pradesh',
  'Maharashtra',
  'Manipur',
  'Meghalaya',
  'Mizoram',
  'Nagaland',
  'Odisha',
  'Puducherry',
  'Punjab',
  'Rajasthan',
  'Sikkim',
  'Tamil Nadu',
  'Telangana',
  'Tripura',
  'Uttar Pradesh',
  'Uttarakhand',
  'West Bengal',
]; // dart format off

class AddressForm extends StatefulWidget {
  const AddressForm({super.key, this.address});
  final Address? address;
  @override
  State<AddressForm> createState() => _AddressFormState();
}

class _AddressFormState extends State<AddressForm> {
  final _form = GlobalKey<FormState>();
  late final _a = widget.address;
  late final _c = {
    'address_title': TextEditingController(text: _a?.title ?? 'Home'),
    'address_line1': TextEditingController(text: _a?.line1),
    'address_line2': TextEditingController(text: _a?.line2),
    'pincode': TextEditingController(text: _a?.pincode),
    'city': TextEditingController(text: _a?.city),
    'phone': TextEditingController(text: _a?.phone ?? context.read<Session>().mobile),
  };
  late String? _state = _states.contains(_a?.state) ? _a!.state : null;

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final r = await attempt(
      context,
      () => context.read<Api>().post('account.save_address', {
        for (final e in _c.entries) e.key: e.value.text.trim(),
        'state': _state,
        'name': ?_a?.id,
      }),
    );
    if (r != null && mounted) Navigator.pop(context, Address(r as Json));
  }

  Widget _field(String key, String label, {int? digits, bool optional = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      key: Key(key),
      controller: _c[key],
      keyboardType: digits == null ? TextInputType.streetAddress : TextInputType.number,
      textCapitalization: TextCapitalization.words,
      inputFormatters: [
        if (digits != null) ...[FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(digits)],
      ],
      decoration: InputDecoration(labelText: label),
      validator: (v) {
        final text = (v ?? '').trim();
        if (text.isEmpty) return optional ? null : 'Fill this in';
        return digits != null && text.length != digits ? 'Enter $digits digits' : null;
      },
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_a == null ? 'Add an address' : 'Edit address')),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _field('address_line1', 'House number, building, street'),
          _field('address_line2', 'Area or landmark (optional)', optional: true),
          _field('pincode', 'PIN code', digits: 6),
          _field('city', 'City'),
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: DropdownButtonFormField<String>(
              key: const Key('state'),
              initialValue: _state,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'State'),
              items: [for (final s in _states) DropdownMenuItem(value: s, child: Text(s))],
              onChanged: (v) => _state = v,
              validator: (v) => v == null ? 'Choose a state' : null,
            ),
          ),
          _field('phone', 'Phone for delivery', digits: 10),
          _field('address_title', 'Save as'),
          BusyButton(label: 'Save address', onPressed: _save),
        ],
      ),
    ),
  );
}
