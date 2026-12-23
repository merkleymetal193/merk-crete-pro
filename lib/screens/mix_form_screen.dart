import 'dart:async';

import 'package:flutter/material.dart';

import '../hub/doc_read.dart';
import '../hub/ticket_reader.dart';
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

/// Re-upload Mix: the new document's values go onto the same saved mix (same
/// id, so Save Mix updates it). Blank reads never wipe a value; the nickname
/// is the inspector's and is never touched.
void reuploadOnto(SavedMix m, Map<String, String> fields, {List<dynamic>? materials, required String sourceFile, required String photoPath}) {
  for (final e in fields.entries) {
    if (e.value.trim().isNotEmpty) m.fields[e.key] = e.value;
  }
  if (materials != null) m.materials = materials;
  m.sourceFile = sourceFile;
  m.photoPath = photoPath;
}

String _mixNameKey(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), '');

/// One name, one mix: the saved mix with this official name (case and spaces
/// ignored), or null when none matches.
SavedMix? savedMixByName(List<SavedMix> mixes, String name) {
  final k = _mixNameKey(name);
  if (k.isEmpty) return null;
  for (final m in mixes) {
    if (_mixNameKey(m.officialName) == k) return m;
  }
  return null;
}

/// Upload Mix from the list: a document whose name matches a saved mix goes
/// onto a copy of that mix (same id, nickname kept, blank reads never wipe a
/// value; Save Mix then updates it). No match: a new mix.
({SavedMix mix, bool matched}) mixForUpload(List<SavedMix> mixes, Map<String, String> fields,
    {required List<dynamic> materials, required String sourceFile, required String photoPath}) {
  final hit = savedMixByName(mixes, fields['official_name'] ?? '');
  if (hit == null) {
    return (mix: SavedMix(id: newFieldId(), fields: fields, materials: materials, sourceFile: sourceFile, photoPath: photoPath), matched: false);
  }
  final m = hit.copy();
  reuploadOnto(m, fields, materials: materials, sourceFile: sourceFile, photoPath: photoPath);
  return (mix: m, matched: true);
}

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

  /// Set after Re-upload Mix: the new document's read, shown like Upload.
  UploadInfo? _reupload;
  int _rev = 0;

  /// Re-upload Mix (saved mix): reads the new document onto this same mix.
  /// Every field the new document has replaces the old value; the nickname
  /// and anything the document leaves blank stay. Check, then Save Mix
  /// updates this mix (no second copy).
  Future<void> _reuploadMix() async {
    final doc = await pickDocument(context, title: 'Re-upload Mix');
    if (doc == null || !mounted) return;
    final nav = Navigator.of(context);
    showDialog<void>(context: context, barrierDismissible: false, builder: (_) => const Center(child: CircularProgressIndicator()));
    try {
      final (read, jpeg) = await readDocument(doc, kind: 'concrete_mix_design');
      nav.pop();
      final fields = mixFieldsFromRead(read);
      final rel = await widget.store.savePhoto(jpeg, 'mix_design.jpg');
      if (!mounted) return;
      setState(() {
        reuploadOnto(m, fields, materials: read['materials'] is List ? read['materials'] as List : null, sourceFile: doc.name, photoPath: rel);
        _reupload = UploadInfo(doc.name, fields.length, rel);
        _rev++;
      });
    } catch (e) {
      nav.pop();
      if (mounted) toast(context, readErrorText(e));
    }
  }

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
    unawaited(widget.store.pushMixToHub(m)); // ADD (1.0.0+20): share to Hub mix_designs
    widget.onSaved?.call(m);
    if (mounted) Navigator.of(context).pop(m);
  }

  Widget _f(String key) {
    final label = key == 'official_name' && widget.upload == null ? 'Official mix name (from document)' : (mixFieldLabels[key] ?? key);
    return LabeledField(
      key: ValueKey(_rev == 0 ? 'mix-$key' : 'mix-$key-$_rev'),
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
    final up = widget.upload ?? _reupload;
    return FieldPage(children: [
      TopBar(
        title: widget.upload != null ? 'Upload Mix' : (widget.isNew ? 'New Mix' : 'Edit Mix'),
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
      if (!widget.isNew && widget.upload == null)
        BigButton('Re-upload Mix', key: const ValueKey('mix-reupload'), icon: Icons.upload_outlined, style: BtnStyle.mint, onPressed: _reuploadMix),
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
