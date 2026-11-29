import 'package:flutter/material.dart';

import '../models.dart';
import '../report.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/common.dart';

class UploadInfo {
  const UploadInfo(this.fileName, this.fieldsRead, this.photoPath);
  final String fileName;
  final int fieldsRead;
  final String photoPath;
}

/// The full mix field list (old Field Edit Mix + nickname / official name,
/// cement factor and acceptance age).
const mixFormLayout = <List<String>>[
  ['official_name'],
  ['mix_id'],
  ['supplier'],
  ['batch_plant'],
  ['design_strength_psi', 'required_strength_psi'],
  ['acceptance_age_days', 'unit_weight_pcf'],
  ['slump_min_in', 'slump_max_in'],
  ['air_min_pct', 'air_max_pct'],
  ['wc_ratio', 'cement_factor'],
  ['materials_text'],
  ['source_date'],
  ['revision'],
  ['approval_ref'],
];

const mixNumberKeys = {
  'design_strength_psi', 'required_strength_psi', 'acceptance_age_days', 'unit_weight_pcf', 'slump_min_in', 'slump_max_in',
  'air_min_pct', 'air_max_pct', 'wc_ratio', 'cement_factor',
};

class MixFormScreen extends StatefulWidget {
  const MixFormScreen({super.key, required this.store, required this.mix, required this.isNew, this.upload, this.onSaved});
  final FieldStore store;
  final SavedMix mix;
  final bool isNew;
  final UploadInfo? upload;
  final ValueChanged<SavedMix>? onSaved;

  @override
  State<MixFormScreen> createState() => _MixFormScreenState();
}

class _MixFormScreenState extends State<MixFormScreen> {
  SavedMix get m => widget.mix;

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (m.isBlank) {
      toast(context, 'Type at least one field before saving.');
      return;
    }
    final i = widget.store.mixes.indexWhere((x) => x.id == m.id);
    if (i >= 0) {
      widget.store.mixes[i] = m;
    } else {
      widget.store.mixes.add(m);
    }
    await widget.store.changed();
    widget.onSaved?.call(m);
    if (mounted) Navigator.of(context).pop(m);
  }

  Widget _f(String key) {
    final label = key == 'official_name' && widget.upload == null ? 'Official mix name (from document)' : (mixFieldLabels[key] ?? key);
    return LabeledField(
      key: ValueKey('mix-$key'),
      label: label,
      value: m.fields[key] ?? '',
      number: mixNumberKeys.contains(key),
      tall: key == 'materials_text',
      hint: mixNumberKeys.contains(key) ? '—' : null,
      onChanged: (v) => m.fields[key] = v,
    );
  }

  @override
  Widget build(BuildContext context) {
    final up = widget.upload;
    return FieldPage(children: [
      TopBar(
        title: up != null ? 'Upload Mix' : (widget.isNew ? 'New Mix' : 'Edit Mix'),
        subtitle: up != null ? 'Read from mix design · check, then Save' : 'Type it in · all fields',
      ),
      if (up != null)
        FieldCard(padding: const EdgeInsets.fromLTRB(16, 14, 16, 14), children: [
          Row(children: [
            Container(
              width: 62,
              height: 80,
              decoration: BoxDecoration(color: Colors.white, border: Border.all(color: MerkColors.outline), borderRadius: BorderRadius.circular(6)),
              child: const Icon(Icons.description_outlined, color: MerkColors.muted, size: 28),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(up.fileName, style: const TextStyle(fontWeight: FontWeight.w700, color: MerkColors.ink)),
                Text('${up.fieldsRead} fields read · ${mixFieldLabels.length - up.fieldsRead} blank', style: const TextStyle(color: MerkColors.muted, fontSize: 14)),
              ]),
            ),
          ]),
        ]),
      LabeledField(
        key: const ValueKey('mix-nickname'),
        label: 'Nickname (optional, you type it)',
        value: m.nickname,
        hint: 'Type a nickname',
        onChanged: (v) => m.nickname = v,
      ),
      for (final row in mixFormLayout) row.length == 1 ? _f(row.first) : Pair(_f(row[0]), _f(row[1])),
      BigButton('Save Mix', key: const ValueKey('mix-save'), top: 18, onPressed: _save),
      if (!widget.isNew)
        BigButton('Delete Mix', style: BtnStyle.outlineInk, onPressed: () async {
          if (!await confirm(context, title: 'Delete this mix?', body: 'Samples that already used it keep their copy.')) return;
          widget.store.mixes.removeWhere((x) => x.id == m.id);
          await widget.store.changed();
          if (context.mounted) Navigator.of(context).pop();
        }),
    ]);
  }
}
