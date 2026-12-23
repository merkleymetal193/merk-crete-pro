import 'package:flutter/material.dart';

import '../hub/doc_read.dart';
import '../hub/document_image.dart';
import '../models.dart';
import '../store.dart';
import '../test_info.dart';
import '../widgets/common.dart';
import '../widgets/time_edit.dart';

/// Every lab-form field, plain labels. Filled from the sample, its mix and its
/// ticket; any field can be typed over.
class TestInfoScreen extends StatefulWidget {
  const TestInfoScreen({super.key, required this.store, required this.day, required this.sample});
  final FieldStore store;
  final FieldDay day;
  final FieldSample sample;
  @override
  State<TestInfoScreen> createState() => _TestInfoScreenState();
}

class _TestInfoScreenState extends State<TestInfoScreen> {
  FieldSample get s => widget.sample;
  FieldDay get d => widget.day;

  String get _measureCode => widget.store.measureById(s.measureId)?.code ?? '';

  String _v(String key) => effectiveInfo(s, key, day: d, measureCode: _measureCode);

  void _set(String key, String v) {
    setInfo(s, key, v);
    widget.store.changed();
    // 1.0.0+22: redraw so a box scrolled off and back shows what was typed.
    setState(() {});
  }

  Future<void> _editTime(String key) async {
    DateTime? initial;
    String label;
    switch (key) {
      case 'date_batched':
      case 'time_batched':
        initial = s.batchedAt;
        label = 'Batched';
      case 'time_placed':
        initial = s.times[TruckTime.placed];
        label = 'Placed';
      case 'time_sampled':
        initial = s.times[TruckTime.sampled];
        label = 'Sampled';
      default:
        initial = effectiveCastAt(s); // 1.0.0+18: cast on the calendar day it happened
        label = 'Specimens cast';
    }
    final r = await editTimeDialog(context, label: label, initial: initial, day: d.date);
    if (r == null) return;
    switch (key) {
      case 'date_batched':
      case 'time_batched':
        s.batchedAt = r.value;
      case 'time_placed':
        s.times[TruckTime.placed] = r.value;
      case 'time_sampled':
        s.times[TruckTime.sampled] = r.value;
      default:
        s.times[TruckTime.cast] = r.value;
    }
    await widget.store.changed();
    if (mounted) setState(() {});
  }

  Widget _field(InfoField f) {
    final time = timeInfoKeys.contains(f.key);
    final computed = computedInfoKeys.contains(f.key);
    return LabeledField(
      key: ValueKey('ti-${f.key}'),
      label: f.label,
      value: _v(f.key),
      number: f.kind == InfoKind.number,
      tall: f.kind == InfoKind.tall,
      onTap: time ? () => _editTime(f.key) : null,
      readOnly: computed,
      onChanged: time || computed ? null : (v) => _set(f.key, v),
    );
  }

  List<Widget> _fields(List<InfoField> list) {
    final out = <Widget>[];
    var i = 0;
    while (i < list.length) {
      final f = list[i];
      if (f.pair && i + 1 < list.length && list[i + 1].pair) {
        out.add(Pair(_field(f), _field(list[i + 1])));
        i += 2;
      } else {
        out.add(_field(f));
        i++;
      }
      if (f.key == 'sampling_location') out.add(_samplingChips());
    }
    return out;
  }

  Widget _label(String t) => Padding(padding: const EdgeInsets.fromLTRB(2, 8, 2, 5), child: Text(t, style: const TextStyle(fontSize: 13, color: Color(0xFF5E6772))));

  Widget _samplingChips() {
    final cur = s.info['sampling_method'] ?? '';
    final other = cur.isNotEmpty && !samplingMethods.contains(cur);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _label('Sampling method note'),
      Wrap(children: [
        for (final m in samplingMethods)
          Chip2(m, key: ValueKey('sm-$m'), selected: cur == m, onTap: () => setState(() => _set('sampling_method', cur == m ? '' : m))),
        Chip2(other ? cur : '…', selected: other, onTap: () async {
          final t = await _askText('Sampling method note', other ? cur : '');
          if (t != null) setState(() => _set('sampling_method', t));
        }),
      ]),
    ]);
  }

  Future<String?> _askText(String title, String initial) async {
    var v = initial;
    return showFieldDialog<String>(
      context,
      (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        LabeledField(key: const ValueKey('ask-text'), label: title, value: initial, autocorrect: false, onChanged: (x) => v = x),
        Row(children: [
          Expanded(child: BigButton('Cancel', style: BtnStyle.outlineInk, onPressed: () => Navigator.pop(ctx))),
          const SizedBox(width: 10),
          Expanded(child: BigButton('Save', key: const ValueKey('ask-save'), onPressed: () => Navigator.pop(ctx, v.trim()))),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FieldPage(header: TopBar(title: 'Test Info', subtitle: '${s.name} · ${[if (sampleWo(d, s).isNotEmpty) sampleWo(d, s), mdy(d.date)].join(' · ')}'), children: [
      for (final sec in infoSections) ...[
        SectionTitle(sec.title),
        FieldCard(children: [
          ..._fields(sec.fields),
          if (sec.title == 'Test specimens') ..._specimens(),
        ]),
      ],
      BigButton('Done', key: const ValueKey('ti-done'), top: 16, onPressed: () {
        FocusManager.instance.primaryFocus?.unfocus();
        Navigator.of(context).pop();
      }),
    ]);
  }

  List<Widget> _specimens() => [
        _label('Cylinder size / type'),
        Wrap(children: [
          for (final z in specimenSizes)
            Chip2(z, key: ValueKey('size-$z'), selected: s.specimenSize == z, onTap: () {
              setState(() => s.specimenSize = z);
              widget.store.changed();
            }),
        ]),
        LabeledField(
          key: ValueKey('ti-count-${s.breaks.length}'),
          label: 'Number of specimens',
          value: specimenCount(s),
          integer: true,
          onChanged: (v) {
            s.info['specimens_count'] = v;
            widget.store.changed();
            setState(() {}); // 1.0.0+22: same as _set, survives scrolling
          },
        ),
        _label('Break schedule (days) · test group'),
        Wrap(children: [
          for (var i = 0; i < s.breaks.length; i++)
            Chip2(s.breaks[i], key: ValueKey('break-$i'), selected: true, onTap: () {
              setState(() {
                s.breaks.removeAt(i);
                s.info.remove('specimens_count');
              });
              widget.store.changed();
            }),
          Chip2('+ age', key: const ValueKey('break-add'), onTap: () async {
            final t = await _askText('Break age (days, or H)', '');
            if (t == null || t.isEmpty) return;
            final norm = t.toUpperCase() == 'H' ? 'H' : (int.tryParse(t)?.toString() ?? '');
            if (norm.isEmpty) return;
            setState(() {
              s.breaks.add(norm);
              s.info.remove('specimens_count');
            });
            widget.store.changed();
          }),
        ]),
        Muted('Saved as: ${breaksLabel(s)}', top: 4),
        // Storyboard 26: the cylinders photo goes to Master with the truck
        // ticket and mix design photos.
        BigButton(
          s.photos.any((p) => p.kind == 'cylinders') ? 'Retake cylinders photo' : 'Cylinders photo',
          key: const ValueKey('ti-cylinders-photo'),
          icon: Icons.photo_camera_outlined,
          style: BtnStyle.outline,
          top: 12,
          onPressed: _cylindersPhoto,
        ),
        if (s.photos.any((p) => p.kind == 'cylinders')) const Muted('Cylinders photo attached ✓', top: 4),
      ];

  Future<void> _cylindersPhoto() async {
    final doc = await pickDocument(context, title: 'Cylinders photo');
    if (doc == null || !mounted) return;
    try {
      final pages = await prepareDocumentPagesForRead(bytes: doc.bytes, filename: doc.name, mime: doc.mime);
      final rel = await widget.store.savePhoto(pages.first.bytes, 'cylinders.jpg');
      s.photos.removeWhere((p) => p.kind == 'cylinders');
      s.photos.add(FieldPhoto(id: newFieldId(), kind: 'cylinders', path: rel, name: doc.name));
      await widget.store.changed();
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) toast(context, "Couldn't open that picture. Try another.");
    }
  }
}
