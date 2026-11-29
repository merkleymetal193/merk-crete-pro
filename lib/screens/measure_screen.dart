import 'package:flutter/material.dart';

import '../models.dart';
import '../store.dart';
import '../widgets/common.dart';

class MeasureScreen extends StatelessWidget {
  const MeasureScreen({super.key, required this.store});
  final FieldStore store;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => FieldPage(children: [
        const TopBar(title: 'UW Measure', subtitle: 'Saved on this phone · storage only'),
        BigButton('+ Add Air Meter', key: const ValueKey('uw-add'), onPressed: () => editMeasure(context, store, null)),
        const SectionTitle('Saved measures'),
        if (store.measures.isEmpty) const Muted('No saved measures yet.', size: 15),
        for (final m in store.measures)
          ListRow(title: m.name.isEmpty ? m.code : m.name, lines: ['ID ${m.code}'], onTap: () => editMeasure(context, store, m)),
      ]),
    );
  }
}

/// Add Air Meter dialog: Name, ID number, VOM, Tare. Manual entry only.
Future<UwMeasure?> editMeasure(BuildContext context, FieldStore store, UwMeasure? existing) async {
  final m = existing == null ? UwMeasure(id: newFieldId()) : UwMeasure.fromJson(existing.toJson());
  String? err;
  final saved = await showFieldDialog<UwMeasure>(
    context,
    (ctx) => StatefulBuilder(
      builder: (ctx, setD) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(existing == null ? 'Add Air Meter' : 'Edit Air Meter', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        LabeledField(key: const ValueKey('uw-name'), label: 'Name', value: m.name, onChanged: (v) => m.name = v),
        LabeledField(key: const ValueKey('uw-code'), label: 'ID number', value: m.code, autocorrect: false, capitalization: TextCapitalization.characters, onChanged: (v) => m.code = v),
        Pair(
          LabeledField(key: const ValueKey('uw-vom'), label: 'VOM (ft³)', value: m.vom, number: true, onChanged: (v) => m.vom = v),
          LabeledField(key: const ValueKey('uw-tare'), label: 'Tare (lb)', value: m.tare, number: true, onChanged: (v) => m.tare = v),
        ),
        if (err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err!, style: const TextStyle(color: Color(0xFFC0392B)))),
        Row(children: [
          Expanded(child: BigButton('Cancel', style: BtnStyle.outlineInk, onPressed: () => Navigator.pop(ctx))),
          const SizedBox(width: 10),
          Expanded(
            child: BigButton('Save', key: const ValueKey('uw-save'), onPressed: () {
              if (m.name.trim().isEmpty && m.code.trim().isEmpty) {
                setD(() => err = 'Type a name or ID number.');
                return;
              }
              Navigator.pop(ctx, m);
            }),
          ),
        ]),
        if (existing != null)
          TextButton(
            onPressed: () async {
              store.measures.removeWhere((x) => x.id == existing.id);
              await store.changed();
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Delete this measure', style: TextStyle(color: Color(0xFF5E6772))),
          ),
      ]),
    ),
  );
  if (saved == null) return null;
  final i = store.measures.indexWhere((x) => x.id == saved.id);
  if (i >= 0) {
    store.measures[i] = saved;
  } else {
    store.measures.add(saved);
  }
  await store.changed();
  return saved;
}
