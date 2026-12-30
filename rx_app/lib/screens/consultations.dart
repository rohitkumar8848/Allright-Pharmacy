import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../config.dart';
import '../models.dart';
import '../state.dart';
import '../widgets.dart';

class DoctorsScreen extends StatelessWidget {
  const DoctorsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = context.read<Api>();
    return Scaffold(
      appBar: AppBar(title: const Text('Talk to a doctor')),
      body: Loader<List<Doctor>>(
        load: () async => [for (final d in await api.get('consultation.doctors') as List) Doctor(d as Json)],
        builder: (context, list, reload) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Free video call. If you need medicine, the doctor writes a prescription that you can order with. '
              'In an emergency, call 112 or go to a hospital.',
            ),
            const SizedBox(height: 16),
            if (list.isEmpty) const Text('No doctor is available right now.'),
            for (final d in list)
              Card.outlined(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(d.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                      Text([d.qualification, d.speciality].where((s) => s.isNotEmpty).join(', ')),
                      if (d.languages.isNotEmpty) Text('Speaks ${d.languages}'),
                      Text('Registration ${d.registration}'),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: d.slots.isEmpty
                            ? null
                            : () async {
                                if (!await ensureSignedIn(context) || !context.mounted) return;
                                await open<void>(context, _BookScreen(d));
                                await reload();
                              },
                        child: Text(d.slots.isEmpty ? 'No free times' : 'Book, next ${prettyTime(d.slots.first)}'),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BookScreen extends StatefulWidget {
  const _BookScreen(this.doctor);
  final Doctor doctor;
  @override
  State<_BookScreen> createState() => _BookScreenState();
}

class _BookScreenState extends State<_BookScreen> {
  late final _patient = TextEditingController(text: context.read<Session>().name);
  final _age = TextEditingController(), _symptoms = TextEditingController();
  late String _day = widget.doctor.slots.first.substring(0, 10);
  String? _slot, _gender;
  bool _consent = false;

  @override
  void dispose() {
    _patient.dispose();
    _age.dispose();
    _symptoms.dispose();
    super.dispose();
  }

  Future<void> _book() async {
    if (_slot == null) return toast(context, 'Choose a time.');
    if (_patient.text.trim().isEmpty || _age.text.isEmpty || _gender == null || _symptoms.text.trim().isEmpty) {
      return toast(context, 'Fill in every field, so the doctor can prepare.');
    }
    final r = await attempt(
      context,
      () => context.read<Api>().post('consultation.book', {
        'doctor': widget.doctor.id,
        'starts_on': _slot,
        'patient_name': _patient.text.trim(),
        'age': int.parse(_age.text),
        'gender': _gender,
        'symptoms': _symptoms.text.trim(),
        'consent': _consent,
      }),
    );
    if (r == null || !mounted) return;
    await Navigator.of(
      context,
    ).pushReplacement(MaterialPageRoute<void>(builder: (_) => ConsultationScreen(id: (r as Json)['name'] as String)));
  }

  @override
  Widget build(BuildContext context) {
    final slots = widget.doctor.slots;
    final days = {for (final s in slots) s.substring(0, 10)};
    const gap = SizedBox(height: 16);
    return Scaffold(
      appBar: AppBar(title: Text(widget.doctor.name)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final d in days)
                ChoiceChip(
                  label: Text(prettyDate(d).split(' ').take(2).join(' ')),
                  selected: d == _day,
                  onSelected: (_) => setState(() {
                    _day = d;
                    _slot = null;
                  }),
                ),
            ],
          ),
          const Divider(height: 24),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in slots.where((s) => s.startsWith(_day)))
                ChoiceChip(
                  label: Text(prettyTime(s).split(', ').last),
                  selected: s == _slot,
                  onSelected: (_) => setState(() => _slot = s),
                ),
            ],
          ),
          gap,
          TextField(
            key: const Key('c_patient'),
            controller: _patient,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Patient name'),
          ),
          gap,
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 96,
                child: TextField(
                  key: const Key('c_age'),
                  controller: _age,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
                  decoration: const InputDecoration(labelText: 'Age'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  children: [
                    for (final g in const ['Female', 'Male', 'Other'])
                      ChoiceChip(
                        label: Text(g),
                        selected: g == _gender,
                        onSelected: (_) => setState(() => _gender = g),
                      ),
                  ],
                ),
              ),
            ],
          ),
          gap,
          TextField(
            key: const Key('c_symptoms'),
            controller: _symptoms,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
              labelText: 'What is the problem?',
              helperText: 'Include medicines you take and any allergies',
            ),
          ),
          gap,
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _consent,
            onChanged: (v) => setState(() => _consent = v ?? false),
            title: const Text('I agree to consult this doctor by video and to share these details with them.'),
          ),
          gap,
          BusyButton(label: 'Book for free', onPressed: _consent ? _book : null),
        ],
      ),
    );
  }
}

class ConsultationsScreen extends StatelessWidget {
  const ConsultationsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = context.read<Api>();
    return Scaffold(
      appBar: AppBar(title: const Text('Doctor consultations')),
      body: Loader<List<Json>>(
        load: () async => (await api.get('consultation.mine') as List).cast<Json>(),
        builder: (context, list, reload) {
          Future<void> show(Widget screen) async {
            await open<void>(context, screen);
            await reload();
          }

          return list.isEmpty
              ? Notice(
                  icon: Icons.videocam_outlined,
                  title: 'No consultations yet',
                  action: 'Talk to a doctor',
                  onAction: () => show(const DoctorsScreen()),
                )
              : ListView(
                  children: [
                    for (final c in list)
                      ListTile(
                        title: Text(c['doctor_name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text('${prettyTime(c['starts_on'] as String)}, for ${c['patient_name']}'),
                        trailing: Tag(c['status'] as String),
                        onTap: () => show(ConsultationScreen(id: c['name'] as String)),
                      ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: OutlinedButton(
                        onPressed: () => show(const DoctorsScreen()),
                        child: const Text('Book another'),
                      ),
                    ),
                  ],
                );
        },
      ),
    );
  }
}

class ConsultationScreen extends StatelessWidget {
  const ConsultationScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context) {
    final api = context.read<Api>();
    return Scaffold(
      appBar: AppBar(title: const Text('Consultation')),
      body: Loader<Json>(
        load: () async => await api.get('consultation.get', {'name': id}) as Json,
        builder: (context, c, reload) {
          final booked = c['status'] == 'Booked';
          final medicines = (c['medicines'] as List).cast<Json>();
          const bold = TextStyle(fontWeight: FontWeight.w700);
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(prettyTime(c['starts_on'] as String), style: Theme.of(context).textTheme.headlineSmall),
                  ),
                  Tag(c['status'] as String),
                ],
              ),
              const SizedBox(height: 8),
              Text(c['doctor_name'] as String, style: bold),
              Text('${c['qualification']}, registration ${c['registration_no']}'),
              const SizedBox(height: 16),
              Text('For ${c['patient_name']}', style: bold),
              Text(c['symptoms'] as String),
              if (booked) ...[
                const SizedBox(height: 24),
                if (c['video_url'] != '')
                  FilledButton.icon(
                    onPressed: () =>
                        launchUrl(Uri.parse(c['video_url'] as String), mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.videocam_outlined),
                    label: const Text('Join the video call'),
                  )
                else
                  const Text('The doctor will contact you at this time.'),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () async {
                    if (!await confirm(
                      context,
                      'Cancel this consultation?',
                      'Someone else can then take this time.',
                      'Cancel it',
                    )) {
                      return;
                    }
                    if (!context.mounted) return;
                    await attempt(context, () => api.post('consultation.cancel', {'name': id}));
                    await reload();
                  },
                  child: const Text('Cancel consultation'),
                ),
              ],
              if (c['diagnosis'] != '') ...[
                const Divider(height: 32),
                const Text('Provisional diagnosis', style: bold),
                Text(c['diagnosis'] as String),
              ],
              if (medicines.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text('Medicines', style: bold),
                for (final m in medicines)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.medication_outlined, color: Config.brand),
                    title: Text(m['medicine'] as String),
                    subtitle: Text('${m['dosage']}, for ${m['days']} days${m['note'] == '' ? '' : '. ${m['note']}'}'),
                  ),
                const Text('Add these from search. This prescription is already in your list at checkout.'),
              ],
              if (c['advice'] != '') ...[
                const SizedBox(height: 16),
                const Text('Advice', style: bold),
                Text(c['advice'] as String),
              ],
            ],
          );
        },
      ),
    );
  }
}
