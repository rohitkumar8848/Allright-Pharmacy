import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../config.dart';
import '../models.dart';
import '../state.dart';
import '../widgets.dart';
import 'consultations.dart';

/// Lists prescriptions. With [pick] it pops with the one the customer taps.
class PrescriptionsScreen extends StatelessWidget {
  const PrescriptionsScreen({super.key, this.pick = false});
  final bool pick;

  @override
  Widget build(BuildContext context) {
    final api = context.read<Api>();
    final signedIn = context.select<Session, bool>((s) => s.signedIn);
    return Scaffold(
      appBar: AppBar(title: Text(pick ? 'Choose a prescription' : 'Prescriptions')),
      body: !signedIn
          ? const SignInPrompt('Your prescriptions are private to your account.')
          : Loader<List<Prescription>>(
              load: () async => [for (final p in await api.get('prescription.mine') as List) Prescription(p as Json)],
              builder: (context, all, reload) {
                final list = pick ? all.where((p) => p.usable).toList() : all;
                Future<void> add() async {
                  final rx = await uploadPrescription(context);
                  if (rx == null || !context.mounted) return;
                  if (pick) {
                    Navigator.pop(context, rx);
                  } else {
                    await reload();
                  }
                }

                if (list.isEmpty) {
                  return Notice(
                    icon: Icons.description_outlined,
                    title: 'No prescriptions yet',
                    body: 'Take a photo that shows the doctor, the date, the patient and every medicine.',
                    action: 'Upload a prescription',
                    onAction: add,
                  );
                }
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    for (final rx in list)
                      Card.outlined(
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          onTap: () => pick
                              ? Navigator.pop(context, rx)
                              : open<void>(
                                  context,
                                  rx.consultation.isEmpty ? _PagesScreen(rx) : ConsultationScreen(id: rx.consultation),
                                ),
                          title: Text(rx.patient, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            [
                              rx.consultation.isEmpty
                                  ? 'Uploaded ${prettyDate(rx.date)}'
                                  : 'From a consultation, ${prettyDate(rx.date)}',
                              if (rx.validTill != null) 'Valid till ${prettyDate(rx.validTill!)}',
                              if (rx.reason.isNotEmpty) rx.reason,
                            ].join('\n'),
                          ),
                          trailing: Tag(
                            rx.status == 'Uploaded' && rx.consultation.isNotEmpty ? 'Ready to use' : rx.status,
                            color: switch (rx.status) {
                              'Approved' => Config.brand,
                              'Uploaded' => Config.saving,
                              _ => Theme.of(context).colorScheme.error,
                            },
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: add,
                      icon: const Icon(Icons.add_a_photo_outlined),
                      label: const Text('Upload a prescription'),
                    ),
                  ],
                );
              },
            ),
    );
  }
}

Future<Prescription?> uploadPrescription(BuildContext context) async {
  if (!await ensureSignedIn(context) || !context.mounted) return null;
  return open<Prescription>(context, const _UploadScreen());
}

class _UploadScreen extends StatefulWidget {
  const _UploadScreen();
  @override
  State<_UploadScreen> createState() => _UploadScreenState();
}

class _UploadScreenState extends State<_UploadScreen> {
  static const _maxPages = 5;
  final List<UploadFile> _files = [];
  late final _patient = TextEditingController(text: context.read<Session>().name);

  @override
  void dispose() {
    _patient.dispose();
    super.dispose();
  }

  Future<void> _add(Future<List<XFile>> Function() pick) async {
    final List<XFile> picked;
    try {
      picked = await pick();
    } catch (_) {
      if (mounted) toast(context, 'Could not open that. Allow access in your phone\'s settings.');
      return;
    }
    for (final x in picked) {
      _files.add(UploadFile(x.name, await x.readAsBytes()));
    }
    if (!mounted) return;
    if (_files.length > _maxPages) {
      _files.removeRange(_maxPages, _files.length);
      toast(context, 'You can add up to $_maxPages pages.');
    }
    setState(() {});
  }

  // Re-encoding on the phone keeps uploads small and turns HEIC photos into JPG.
  Future<List<XFile>> _camera() async {
    final x = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2200, imageQuality: 85);
    return [?x];
  }

  Future<List<XFile>> _gallery() => ImagePicker().pickMultiImage(maxWidth: 2200, imageQuality: 85);

  Future<List<XFile>> _pdf() => openFiles(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'PDF',
        extensions: ['pdf'],
        mimeTypes: ['application/pdf'],
        uniformTypeIdentifiers: ['com.adobe.pdf'],
      ),
    ],
  );

  Future<void> _upload() async {
    if (_patient.text.trim().isEmpty) return toast(context, 'Enter the patient\'s name.');
    final r = await attempt(
      context,
      () => context.read<Api>().upload('prescription.upload', {'patient_name': _patient.text.trim()}, _files),
    );
    if (r != null && mounted) Navigator.pop(context, Prescription(r as Json));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Upload a prescription')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Make sure the doctor, date, patient and every medicine can be read.'),
        const SizedBox(height: 16),
        Row(
          children: [
            for (final (label, icon, pick) in [
              ('Camera', Icons.photo_camera_outlined, _camera),
              ('Gallery', Icons.photo_library_outlined, _gallery),
              ('PDF', Icons.picture_as_pdf_outlined, _pdf),
            ])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                    onPressed: () => _add(pick),
                    child: Column(children: [Icon(icon), const SizedBox(height: 4), Text(label)]),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        for (final (i, f) in _files.indexed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: f.name.toLowerCase().endsWith('.pdf')
                ? const Icon(Icons.picture_as_pdf_outlined, size: 40)
                : Image.memory(
                    f.bytes,
                    width: 48,
                    height: 48,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const Icon(Icons.image_outlined, size: 40),
                  ),
            title: Text('Page ${i + 1}'),
            trailing: IconButton(
              tooltip: 'Remove',
              icon: const Icon(Icons.close),
              onPressed: () => setState(() => _files.removeAt(i)),
            ),
          ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('patient'),
          controller: _patient,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Patient name'),
        ),
        const SizedBox(height: 24),
        BusyButton(label: 'Save prescription', onPressed: _files.isEmpty ? null : _upload),
      ],
    ),
  );
}

class _PagesScreen extends StatelessWidget {
  const _PagesScreen(this.rx);
  final Prescription rx;

  @override
  Widget build(BuildContext context) {
    final api = context.read<Api>();
    return Scaffold(
      appBar: AppBar(title: Text(rx.patient)),
      body: PageView(
        children: [
          for (final (i, kind) in rx.pages.indexed)
            kind == 'pdf'
                ? const Notice(icon: Icons.picture_as_pdf_outlined, title: 'This page is a PDF file')
                : Loader<Uint8List>(
                    load: () => api.bytes('prescription.page', {'name': rx.id, 'number': '${i + 1}'}),
                    builder: (_, bytes, _) => InteractiveViewer(
                      child: Center(
                        child: Image.memory(
                          bytes,
                          errorBuilder: (_, _, _) =>
                              const Notice(icon: Icons.broken_image_outlined, title: 'This page cannot be shown'),
                        ),
                      ),
                    ),
                  ),
        ],
      ),
    );
  }
}
