import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../widgets.dart';

class ReturnScreen extends StatefulWidget {
  const ReturnScreen({super.key, required this.order});
  final Json order;
  @override
  State<ReturnScreen> createState() => _ReturnScreenState();
}

class _ReturnScreenState extends State<ReturnScreen> {
  static const _reasons = ['Wrong medicine', 'Damaged or leaking', 'Expired or close to expiry', 'No longer needed'];
  final Map<String, int> _qty = {};
  final _upi = TextEditingController();
  String? _reason;

  bool get _cash => widget.order['payment_status'] != 'Paid';

  @override
  void dispose() {
    _upi.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final r = await attempt(
      context,
      () => context.read<Api>().post('order.request_return', {
        'name': widget.order['name'],
        'items': _qty,
        'reason': _reason,
        'upi_id': _upi.text.trim(),
      }),
    );
    if (r == null || !mounted) return;
    toast(context, 'We got your request. You will hear from us soon.');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.order['returnable'] as Json;
    final names = {for (final l in (widget.order['lines'] as List).cast<Json>()) l['item_code']: l['name'] as String};
    final chosen = _qty.values.any((n) => n > 0);
    return Scaffold(
      appBar: AppBar(title: const Text('Return')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Choose the packs to return'),
          for (final e in left.entries)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(names[e.key] ?? e.key),
              subtitle: Text('Up to ${(e.value as num).toInt()}'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'One less',
                    icon: const Icon(Icons.remove),
                    onPressed: (_qty[e.key] ?? 0) == 0 ? null : () => setState(() => _qty[e.key] = _qty[e.key]! - 1),
                  ),
                  Text('${_qty[e.key] ?? 0}'),
                  IconButton(
                    tooltip: 'One more',
                    icon: const Icon(Icons.add),
                    onPressed: (_qty[e.key] ?? 0) >= (e.value as num)
                        ? null
                        : () => setState(() => _qty[e.key] = (_qty[e.key] ?? 0) + 1),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          const Text('Why?'),
          for (final r in _reasons)
            ChoiceTile(title: r, selected: r == _reason, onTap: () => setState(() => _reason = r)),
          if (_cash) ...[
            const SizedBox(height: 16),
            TextField(
              key: const Key('upi'),
              controller: _upi,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'UPI ID for the refund',
                helperText: 'You paid in cash, so we send the refund here',
              ),
            ),
          ],
          const SizedBox(height: 24),
          BusyButton(label: 'Ask for a return', onPressed: chosen && _reason != null ? _send : null),
        ],
      ),
    );
  }
}
