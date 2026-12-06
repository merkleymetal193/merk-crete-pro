import 'package:flutter/material.dart';

import '../hub/doc_read.dart';
import '../hub/ticket_reader.dart';
import '../models.dart';
import '../store.dart';
import '../widgets/common.dart';
import 'mix_form_screen.dart';

class MixListScreen extends StatelessWidget {
  const MixListScreen({super.key, required this.store});
  final FieldStore store;

  Future<void> _upload(BuildContext context) async {
    final doc = await pickDocument(context, title: 'Upload Mix');
    if (doc == null || !context.mounted) return;
    final nav = Navigator.of(context);
    showDialog<void>(context: context, barrierDismissible: false, builder: (_) => const Center(child: CircularProgressIndicator()));
    try {
      final (read, jpeg) = await readDocument(doc, kind: 'concrete_mix_design');
      nav.pop();
      final fields = mixFieldsFromRead(read);
      final rel = await store.savePhoto(jpeg, 'mix_design.jpg');
      // One name, one mix: the same name updates the mix you already have.
      final r = mixForUpload(store.mixes, fields, materials: read['materials'] is List ? read['materials'] as List : const [], sourceFile: doc.name, photoPath: rel);
      if (!context.mounted) return;
      nav.push(fieldRoute(MixFormScreen(store: store, mix: r.mix, isNew: !r.matched, upload: UploadInfo(doc.name, fields.length, rel))));
    } catch (e) {
      nav.pop();
      if (context.mounted) toast(context, readErrorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final list = [...store.mixes]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return FieldPage(children: [
          const TopBar(title: 'Master Mix', subtitle: 'Saved on this phone · storage only'),
          BigButton('+ Create New Mix', key: const ValueKey('mix-create'), onPressed: () {
            Navigator.of(context).push(fieldRoute(MixFormScreen(store: store, mix: SavedMix(id: newFieldId()), isNew: true)));
          }),
          BigButton('Upload Mix', key: const ValueKey('mix-upload'), icon: Icons.upload_outlined, style: BtnStyle.mint, onPressed: () => _upload(context)),
          const Muted('Upload reads a mix design or truck ticket', center: true),
          const SectionTitle('Saved mixes'),
          if (list.isEmpty) const Muted('No saved mixes yet.', size: 15),
          for (final m in list)
            ListRow(
              title: m.title,
              lines: [if (m.officialName.isNotEmpty && m.officialName != m.title) m.officialName, if (m.mixId.isNotEmpty) 'Mix ID ${m.mixId}'],
              onTap: () => Navigator.of(context).push(fieldRoute(MixFormScreen(store: store, mix: m.copy(), isNew: false))),
            ),
        ]);
      },
    );
  }
}
