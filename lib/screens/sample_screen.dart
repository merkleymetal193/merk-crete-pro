import 'dart:async';

import 'package:flutter/material.dart';

import '../ambient_temp.dart';
import '../remote/remote_ui.dart';
import '../hub/doc_read.dart';
import '../hub/ticket_reader.dart';
import '../models.dart';
import '../sample_voice.dart';
import '../store.dart';
import '../theme.dart';
import '../voice/voice_parse.dart';
import '../widgets/common.dart';
import '../widgets/time_edit.dart';
import 'day_screen.dart';
import 'measure_screen.dart';
import 'mix_form_screen.dart';
import '../test_info.dart';
import 'test_info_screen.dart';

class SampleScreen extends StatefulWidget {
  const SampleScreen({super.key, required this.store, required this.day, required this.sample, this.reader});
  final FieldStore store;
  final FieldDay day;
  final FieldSample sample;
  final TicketReader? reader;

  @override
  State<SampleScreen> createState() => _SampleScreenState();
}

class _SampleScreenState extends State<SampleScreen> {
  FieldStore get store => widget.store;
  FieldSample get s => widget.sample;
  FieldDay get day => widget.day;

  bool _uwOpen = false;
  ResultField? _listening;
  String? _banner;
  bool _busy = false;

  /// Truck time stamped on remote button-down, undone if the press turns out
  /// to be a double click or a hold.
  (TruckTime, DateTime)? _provisional;
  bool _voiceBusy = false;

  @override
  void initState() {
    super.initState();
    final f = store.remote;
    f.onDownStamp = _remoteDown;
    f.onCancelDown = _remoteCancel;
    f.onClick = _remoteLateClick;
    f.onDouble = _remoteDouble;
    f.onHold = _remoteHold;
    f.onNothingStamped = _remoteAllStamped;
    // Keep the audio session warm while a sample is open (Asphalt's fix for
    // the ~4 s gap before the beep).
    unawaited(store.voice.audio.open());
  }

  @override
  void dispose() {
    final f = store.remote;
    if (f.onDownStamp == _remoteDown) {
      f.onDownStamp = null;
      f.onCancelDown = null;
      f.onClick = null;
      f.onDouble = null;
      f.onHold = null;
      f.onNothingStamped = null;
    }
    unawaited(store.voice.audio.close());
    super.dispose();
  }

  // ---------- Bluetooth remote ----------

  bool _remoteDown() {
    if (!mounted) return false;
    final now = DateTime.now();
    final t = store.stampNext(s, at: now);
    if (t == null) return false;
    _provisional = (t, now);
    setState(() {});
    return true;
  }

  void _remoteCancel() {
    final p = _provisional;
    _provisional = null;
    if (p == null) return;
    if (s.times[p.$1] == p.$2) {
      s.times[p.$1] = null;
      store.changed();
      if (mounted) setState(() {});
    }
  }

  void _remoteLateClick(int ageMs) {
    final t = store.stampNext(s, at: DateTime.now().subtract(Duration(milliseconds: ageMs)));
    if (t == null) {
      _remoteAllStamped();
      return;
    }
    if (mounted) setState(() {});
  }

  void _remoteAllStamped() {
    if (mounted) toast(context, 'All truck times stamped. Hold the Bluetooth remote to change one.');
  }

  Future<void> _remoteDouble() async {
    if (_voiceBusy) return;
    final f = s.nextEmptyResult;
    if (f == null) {
      toast(context, 'All tests have a value. Hold the Bluetooth remote to change one.');
      return;
    }
    _voiceBusy = true;
    setState(() => _listening = f);
    try {
      final words = await store.voice.promptAndListen(f.spoken);
      if (words == null) {
        if (mounted) toast(context, 'Turn on the microphone and speech for MERK Crete Pro in the phone Settings.');
        return;
      }
      final done = applySpokenToField(s, f, words);
      await store.changed();
      if (mounted) toast(context, done ?? 'Didn\'t catch a number. Try again.');
    } finally {
      _voiceBusy = false;
      if (mounted) setState(() => _listening = null);
    }
  }

  Future<void> _remoteHold() async {
    if (_voiceBusy) return;
    _voiceBusy = true;
    try {
      await showVoiceCommand(context, store: store, sample: s);
      if (mounted) setState(() {});
    } finally {
      _voiceBusy = false;
    }
  }

  // ---------- hold a result box ----------

  Future<void> _holdStart(ResultField f) async {
    if (_voiceBusy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _voiceBusy = true;
    setState(() => _listening = f);
    final ok = await store.voice.startHold();
    if (!ok) {
      _voiceBusy = false;
      if (mounted) {
        setState(() => _listening = null);
        toast(context, 'Turn on the microphone and speech for MERK Crete Pro in the phone Settings.');
      }
    }
  }

  Future<void> _holdEnd(ResultField f) async {
    if (_listening != f) return;
    final words = await store.voice.stopHold();
    _voiceBusy = false;
    final done = words.trim().isEmpty ? null : applySpokenToField(s, f, words);
    await store.changed();
    if (!mounted) return;
    setState(() => _listening = null);
    if (words.trim().isNotEmpty && done == null) toast(context, 'Didn\'t catch a number. Try again.');
  }

  // ---------- mix ----------

  Future<void> _mixSheet() async {
    final action = await showFieldSheet<String>(
      context,
      (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        const Padding(padding: EdgeInsets.only(bottom: 6), child: Text('Mix for this sample', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
        BigButton('Upload truck ticket', key: const ValueKey('mix-ticket'), icon: Icons.photo_camera_outlined, onPressed: () => Navigator.pop(ctx, 'ticket')),
        BigButton('Load from Master Mix', key: const ValueKey('mix-load'), icon: Icons.science_outlined, style: BtnStyle.mint, onPressed: () => Navigator.pop(ctx, 'load')),
        BigButton('Save ticket to a saved mix', key: const ValueKey('mix-save-ticket'), style: BtnStyle.outline, onPressed: () => Navigator.pop(ctx, 'save')),
        const Muted('Once a mix is picked, everything it knows fills in Test Info automatically. You can still type over any field.', top: 10),
      ]),
    );
    if (!mounted || action == null) return;
    if (action == 'ticket') await _uploadTicket();
    if (action == 'load') await _loadMix();
    if (action == 'save') await _saveTicketAsMix();
  }

  Future<void> _uploadTicket() async {
    final doc = await pickDocument(context, title: 'Upload truck ticket');
    if (doc == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final (read, jpeg) = await readDocument(doc, kind: 'concrete_ticket', reader: widget.reader);
      final rel = await store.savePhoto(jpeg, 'truck_ticket.jpg');
      s.photos.removeWhere((p) => p.kind == 'truck_ticket');
      s.photos.add(FieldPhoto(id: newFieldId(), kind: 'truck_ticket', path: rel, name: doc.name));
      final n = applyTicketToSample(s, read, dayDate: day.date, mixes: store.mixes);
      store.combineSavedMixAfterTicket(s); // ADD (1.0.0+20): Hub saved mix spec fills blanks
      await store.changed();
      final note = ticketMixReplacedNote(s);
      if (mounted) toast(context, note ?? (n == 0 ? 'Ticket read. Nothing new to fill.' : 'Ticket read. $n fields filled.'));
    } catch (e) {
      if (mounted) toast(context, readErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadMix() async {
    if (store.mixes.isEmpty) {
      toast(context, 'No saved mixes yet. Add one in Master Mix.');
      return;
    }
    final m = await showFieldSheet<SavedMix>(
      context,
      (ctx) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.6),
        child: ListView(shrinkWrap: true, children: [
          const Padding(padding: EdgeInsets.only(bottom: 10), child: Text('Load from Master Mix', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
          for (final m in store.mixes)
            ListRow(title: m.title, lines: [if (m.officialName.isNotEmpty && m.officialName != m.title) m.officialName, if (m.mixId.isNotEmpty) 'Mix ID ${m.mixId}'], onTap: () => Navigator.pop(ctx, m)),
        ]),
      ),
    );
    if (m == null) return;
    store.applyMixToSample(s, m);
    await store.changed();
    if (mounted) setState(() {});
  }

  Future<void> _saveTicketAsMix() async {
    SavedMix m;
    if (s.mix.isEmpty && s.ticketRead.isEmpty) {
      // No ticket: use the mix typed in Test Info, when there is one.
      final typed = typedMixFields(s, day: day);
      if (typed.isEmpty) {
        toast(context, 'Upload the truck ticket first.');
        return;
      }
      m = SavedMix(id: newFieldId(), fields: typed);
    } else {
      m = SavedMix(id: newFieldId(), fields: Map.of(s.mix), sourceFile: 'truck ticket');
    }
    await Navigator.of(context).push(fieldRoute(MixFormScreen(
      store: store,
      mix: m,
      isNew: true,
      onSaved: (saved) {
        store.applyMixToSample(s, saved);
        store.changed();
      },
    )));
    if (mounted) setState(() {});
  }

  // ---------- timeline ----------

  Future<void> _editTime(TruckTime t) async {
    final r = await editTimeDialog(context, label: t.label, initial: t == TruckTime.cast ? effectiveCastAt(s) : s.times[t], day: day.date); // 1.0.0+18: cast on its real day
    if (r == null) return;
    s.times[t] = r.value;
    await store.changed();
    if (mounted) setState(() {});
  }

  /// "Copy load info?" Yes / No. Yes = today's carry-over, No = blank sample.
  /// Null when dismissed.
  Future<bool?> _askCopyLoadInfo() => showFieldDialog<bool>(
        context,
        (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Copy load info?', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          Row(children: [
            Expanded(child: BigButton('No', key: const ValueKey('copy-no'), style: BtnStyle.outlineInk, onPressed: () => Navigator.pop(ctx, false))),
            const SizedBox(width: 10),
            Expanded(child: BigButton('Yes', key: const ValueKey('copy-yes'), onPressed: () => Navigator.pop(ctx, true))),
          ]),
        ]),
      );

  // ---------- bottom tiles ----------

  Future<void> _send() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (!s.hasAnyData) {
      toast(context, 'Nothing to send yet.');
      return;
    }
    final r = await store.sendSample(s);
    if (mounted) setState(() => _banner = sendBanner(r));
  }

  Widget _header() {
    return TopBar(
      title: s.name,
      subtitle: [woHeadline(woShown(sampleWo(day, s))), mdy(day.date)].join(' · '),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Semantics(
          button: true,
          label: 'Bluetooth remote help',
          child: InkWell(
            key: const ValueKey('remote-info'),
            customBorder: const CircleBorder(),
            onTap: () => showRemoteInfoSheet(context),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Opacity(
                opacity: 0.85,
                child: Container(
                  width: 20,
                  height: 20,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: MerkColors.accent, width: 1.5)),
                  child: const Text('i', style: TextStyle(color: MerkColors.accent, fontSize: 12, fontWeight: FontWeight.w700, fontStyle: FontStyle.italic, height: 1)),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 2),
        InkWell(
          key: const ValueKey('mix-button'),
          borderRadius: BorderRadius.circular(10),
          onTap: _mixSheet,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(border: Border.all(color: MerkColors.accent, width: 2), borderRadius: BorderRadius.circular(10)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (_busy)
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
              else
                const Icon(Icons.upload_outlined, color: MerkColors.accent, size: 18),
              const SizedBox(width: 4),
              const Text('Mix', style: TextStyle(color: MerkColors.accent, fontSize: 16, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _tile(TruckTime t) {
    // 1.0.0+18 (Chris, Dec 16 8:46 AM): the cast shows on the calendar day it
    // happened (same date every output uses), not the date it was saved with.
    final at = t == TruckTime.cast ? effectiveCastAt(s) : s.times[t];
    final on = at != null;
    return Material(
      color: on ? MerkColors.stamped : MerkColors.tileBlue,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        key: ValueKey('tile-${t.name}'),
        borderRadius: BorderRadius.circular(16),
        onTap: on
            ? null
            : () {
                s.times[t] = DateTime.now();
                store.changed();
                setState(() {});
              },
        onLongPress: () => _editTime(t),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(t.label, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(on ? '${mdy(at)} ${hm(at)}' : 'Tap to stamp', style: const TextStyle(color: Color(0xF2FFFFFF), fontSize: 13, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }

  Widget _grid(List<Widget> tiles) => Column(children: [
        Row(children: [Expanded(child: AspectRatio(aspectRatio: 1.55, child: tiles[0])), const SizedBox(width: 8), Expanded(child: AspectRatio(aspectRatio: 1.55, child: tiles[1]))]),
        const SizedBox(height: 8),
        Row(children: [Expanded(child: AspectRatio(aspectRatio: 1.55, child: tiles[2])), const SizedBox(width: 8), Expanded(child: AspectRatio(aspectRatio: 1.55, child: tiles[3]))]),
      ]);

  bool _ambientBusy = false;

  /// Small refresh button by Ambient temp: the temperature here, right now,
  /// replaces the box. On any trouble the box is left as it is, silently.
  Future<void> _refreshAmbient() async {
    if (_ambientBusy) return;
    setState(() => _ambientBusy = true);
    try {
      final t = await ambientTempNow();
      if (t != null && t.isNotEmpty) {
        s.results[ResultField.ambient] = t;
        await store.changed();
      }
    } catch (_) {
      // Leave the box unchanged.
    } finally {
      if (mounted) setState(() => _ambientBusy = false);
    }
  }

  Widget _ambientRefreshButton() => Semantics(
        button: true,
        label: 'Refresh ambient temp',
        child: InkWell(
          key: const ValueKey('ambient-refresh'),
          customBorder: const CircleBorder(),
          onTap: _refreshAmbient,
          child: Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: MerkColors.mintButton, shape: BoxShape.circle, border: Border.all(color: MerkColors.accent, width: 1.5)),
            child: _ambientBusy
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh, color: MerkColors.accent, size: 18),
          ),
        ),
      );

  Widget _resultField(ResultField f) {
    if (f == ResultField.ambient) {
      return Stack(children: [
        _resultFieldBox(f),
        Positioned(right: 2, top: 2, child: _ambientRefreshButton()),
      ]);
    }
    return _resultFieldBox(f);
  }

  Widget _resultFieldBox(ResultField f) {
    final listening = _listening == f;
    return _HoldBox(
      key: ValueKey('hold-${f.name}'),
      onHoldStart: () => _holdStart(f),
      onHoldEnd: () => _holdEnd(f),
      child: LabeledField(
        key: ValueKey('result-${f.name}'),
        fieldKey: ValueKey('result-field-${f.name}'),
        label: listening ? '${f.label} · Listening…' : f.label,
        value: s.results[f] ?? '',
        number: true,
        onChanged: (v) {
          s.results[f] = v;
          store.changed();
        },
        trailing: Icon(Icons.mic, color: listening ? MerkColors.stamped : MerkColors.accent, size: 20),
      ),
    );
  }

  Widget _uwBox() {
    final m = store.measureById(s.measureId);
    final uw = s.unitWeight;
    if (!_uwOpen) {
      return _HoldBox(
        key: const ValueKey('hold-unitWeight'),
        onHoldStart: () => _holdStart(ResultField.unitWeight),
        onHoldEnd: () => _holdEnd(ResultField.unitWeight),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 8, 2, 5),
            child: Text(_listening == ResultField.unitWeight ? 'Unit weight · Listening…' : 'Unit weight', style: const TextStyle(fontSize: 13, color: MerkColors.muted)),
          ),
          InkWell(
            key: const ValueKey('uw-box'),
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _uwOpen = true),
            child: Container(
              constraints: const BoxConstraints(minHeight: 66),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: MerkColors.outline, width: 1.5)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(uw == null ? 'Unit weight —' : 'Unit weight ${s.unitWeightText} pcf', style: const TextStyle(color: MerkColors.accent, fontWeight: FontWeight.w700, fontSize: 20)),
                Text(
                  [if (m != null) (m.name.isEmpty ? m.code : m.name), if (s.netWeight != null) 'Net ${s.netWeight!.toStringAsFixed(1)} lb', 'tap to open'].join(' · '),
                  style: const TextStyle(color: MerkColors.muted, fontSize: 14),
                ),
              ]),
            ),
          ),
        ]),
      );
    }
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: MerkColors.outline, width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Padding(padding: EdgeInsets.fromLTRB(0, 10, 0, 2), child: Text('UNIT WEIGHT', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700))),
        BigButton(
          m == null ? 'Select measure' : 'Select measure · ${m.name}${m.code.isEmpty ? '' : ' (${m.code})'}',
          key: const ValueKey('uw-select'),
          icon: Icons.scale_outlined,
          style: BtnStyle.mint,
          height: 48,
          fontSize: 16,
          maxLines: 2,
          onPressed: _selectMeasure,
        ),
        LabeledField(key: const ValueKey('uw-tare-f'), label: 'Tare weight (lb)', value: s.tare, number: true, onChanged: (v) => setState(() {
              s.tare = v;
              store.changed();
            })),
        LabeledField(key: const ValueKey('uw-gross-f'), label: 'Gross weight (lb)', value: s.gross, number: true, onChanged: (v) => setState(() {
              s.gross = v;
              store.changed();
            })),
        LabeledField(key: const ValueKey('uw-vom-f'), label: 'Calibrated VOM (ft³)', value: s.vom, number: true, onChanged: (v) => setState(() {
              s.vom = v;
              store.changed();
            })),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(uw == null ? 'Unit weight —' : 'Unit weight ${s.unitWeightText} pcf', key: const ValueKey('uw-result'), style: const TextStyle(color: MerkColors.accent, fontWeight: FontWeight.w700, fontSize: 24)),
        ),
        if (s.netWeight != null) Text('Net ${s.netWeight!.toStringAsFixed(1)} lb', style: const TextStyle(color: MerkColors.muted)),
        const Muted('Net = Gross − Tare · Unit weight = Net ÷ VOM'),
        BigButton('Done', key: const ValueKey('uw-done'), onPressed: () {
          FocusManager.instance.primaryFocus?.unfocus();
          setState(() => _uwOpen = false);
        }),
      ]),
    );
  }

  Future<void> _selectMeasure() async {
    final m = await showFieldSheet<Object>(
      context,
      (ctx) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.6),
        child: ListView(shrinkWrap: true, children: [
          const Padding(padding: EdgeInsets.only(bottom: 10), child: Text('Select measure', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
          for (final m in store.measures) ListRow(title: m.name.isEmpty ? m.code : m.name, lines: ['ID ${m.code}'], onTap: () => Navigator.pop(ctx, m)),
          BigButton('+ Add Air Meter', onPressed: () => Navigator.pop(ctx, 'add')),
        ]),
      ),
    );
    if (!mounted || m == null) return;
    UwMeasure? picked = m is UwMeasure ? m : null;
    if (m == 'add') picked = await editMeasure(context, store, null);
    if (picked == null) return;
    s.measureId = picked.id;
    s.tare = picked.tare;
    s.vom = picked.vom;
    await store.changed();
    if (mounted) setState(() {});
  }

  Widget _bottomTile(String label, Color bg, Color fg, {BorderSide side = BorderSide.none, required VoidCallback onTap, Key? key}) {
    return Material(
      color: bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: side),
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Center(
          child: store.sending && label == 'Send to Master'
              ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: fg))
              : Text(label, textAlign: TextAlign.center, style: TextStyle(color: fg, fontSize: 16, fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final mixTitle = s.mixNickname.trim().isNotEmpty ? s.mixNickname.trim() : (s.mix['official_name'] ?? '').trim();
        return FieldPage(header: _header(), children: [
          LabeledField(label: 'Sample name', value: s.name, readOnly: true),
          const SectionTitle('Details'),
          FieldCard(children: [
            // Type the work order for this test. Blank uses the day's.
            LabeledField(key: const ValueKey('s-wo'), label: 'Work order', value: s.woNumber, hint: woShown(day.woNumber), autocorrect: false, capitalization: TextCapitalization.characters, onChanged: (v) {
              s.woNumber = isValidWo(v) ? normalizeWo(v) : v;
              store.changed();
            }),
            LabeledField(key: const ValueKey('s-truck'), label: 'Truck #', value: s.truck, autocorrect: false, onChanged: (v) {
              s.truck = v;
              store.changed();
            }),
            LabeledField(key: const ValueKey('s-load'), label: 'Load #', value: s.load, autocorrect: false, onChanged: (v) {
              s.load = v;
              store.changed();
            }),
            LabeledField(key: const ValueKey('s-placement'), label: 'Placement / location / stations', value: s.placement, onChanged: (v) {
              s.placement = v;
              store.changed();
            }),
          ]),
          const SectionTitle('Mix'),
          ListRow(
            key: const ValueKey('mix-tile'),
            bottom: 0,
            title: mixTitle.isNotEmpty ? mixTitle : ((s.mix['mix_id'] ?? '').isNotEmpty ? 'Mix ${s.mix['mix_id']}' : 'No mix yet'),
            lines: mixTitle.isEmpty && (s.mix['mix_id'] ?? '').isEmpty
                ? ['Upload a truck ticket or load a saved mix']
                : [
                    if ((s.mix['official_name'] ?? '').isNotEmpty && s.mix['official_name'] != mixTitle) s.mix['official_name']!,
                    if ((s.mix['mix_id'] ?? '').isNotEmpty) 'Mix ID ${s.mix['mix_id']}',
                  ],
            onTap: _mixSheet,
          ),
          const SectionTitle('Timeline'),
          _grid([for (final t in TruckTime.values) _tile(t)]),
          const SectionTitle('Results'),
          FieldCard(children: [
            _resultField(ResultField.ambient),
            _resultField(ResultField.concrete),
            _resultField(ResultField.slump),
            _uwBox(),
            _resultField(ResultField.air),
          ]),
          const SectionTitle('Sample tiles'),
          _grid([
            _bottomTile('New Sample', MerkColors.accent, Colors.white, key: const ValueKey('tile-new'), onTap: () async {
              // The day already has this sample: ask whether to copy its load info.
              final copy = await _askCopyLoadInfo();
              if (copy == null || !mounted) return;
              final n = await store.addSample(day, copyLoadInfo: copy);
              if (context.mounted) Navigator.of(context).pushReplacement(fieldRoute(SampleScreen(store: store, day: day, sample: n, reader: widget.reader)));
            }),
            _bottomTile('Delete Sample', Colors.white, MerkColors.ink, side: const BorderSide(color: MerkColors.ink, width: 2), key: const ValueKey('tile-delete'), onTap: () async {
              final choice = await askSampleDelete(context, title: 'Delete ${s.name}?', inMaster: s.sentAt != null);
              if (choice == null) return;
              if (choice == SampleDeleteChoice.recentlyDeleted) {
                await store.moveSampleToRecentlyDeleted(day, s);
                if (!context.mounted) return;
                toast(context, 'Moved to Recently Deleted.');
              } else {
                final r = await store.deleteSample(day, s);
                if (!context.mounted) return;
                final t = permanentDeleteToast(r);
                if (t != null) toast(context, t);
              }
              Navigator.of(context).pop();
            }),
            _bottomTile('Test Info', MerkColors.mintButton, MerkColors.ink, key: const ValueKey('tile-info'), onTap: () {
              Navigator.of(context).push(fieldRoute(TestInfoScreen(store: store, day: day, sample: s)));
            }),
            _bottomTile('Send to Master', MerkColors.slate, Colors.white, key: const ValueKey('tile-send'), onTap: _send),
          ]),
          if (_banner != null) Banner2(_banner!),
        ]);
      },
    );
  }
}

/// Press and hold anywhere on a result box to record into it; release stops.
/// Uses raw pointer events so it never fights the text field's own taps.
class _HoldBox extends StatefulWidget {
  const _HoldBox({super.key, required this.child, required this.onHoldStart, required this.onHoldEnd});
  final Widget child;
  final VoidCallback onHoldStart;
  final VoidCallback onHoldEnd;
  @override
  State<_HoldBox> createState() => _HoldBoxState();
}

class _HoldBoxState extends State<_HoldBox> {
  Timer? _t;
  Offset? _down;
  bool _holding = false;

  void _cancel() {
    _t?.cancel();
    _t = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (e) {
        _down = e.position;
        _cancel();
        _t = Timer(const Duration(milliseconds: 450), () {
          _holding = true;
          widget.onHoldStart();
        });
      },
      onPointerMove: (e) {
        if (!_holding && _down != null && (e.position - _down!).distance > 12) _cancel();
      },
      onPointerUp: (_) {
        _cancel();
        if (_holding) {
          _holding = false;
          widget.onHoldEnd();
        }
      },
      onPointerCancel: (_) {
        _cancel();
        if (_holding) {
          _holding = false;
          widget.onHoldEnd();
        }
      },
      child: widget.child,
    );
  }
}

/// Bluetooth remote click-and-hold: beep, listen for "test value" commands (any order,
/// several at once), apply them. Truck times are not voice commands.
Future<void> showVoiceCommand(BuildContext context, {required FieldStore store, required FieldSample sample}) async {
  final results = ValueNotifier<List<String>?>(null);
  final nav = Navigator.of(context);
  var open = true;
  unawaited(showFieldDialog<void>(
    context,
    (ctx) => ValueListenableBuilder<List<String>?>(
      valueListenable: results,
      builder: (ctx, r, _) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Icon(Icons.mic, size: 42, color: MerkColors.accent),
        Text(r == null ? 'Listening…' : (r.isEmpty ? "Didn't catch that" : 'Saved'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 2, 0, 12),
          child: Text(r == null ? 'Beep · hold the Bluetooth remote, say a test and a value' : 'Say it again with a test name and a value', textAlign: TextAlign.center, style: const TextStyle(color: MerkColors.muted, fontSize: 14)),
        ),
        for (final row in (r == null
            ? const [('temp 66', 'Concrete temp 66'), ('unit weight 44 point 4', 'Gross wt 44.4'), ('slump 5.5', 'Slump 5.5'), ('delete slump', 'Slump cleared')]
            : [for (final x in r) ('', x)]))
          Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(color: MerkColors.card, borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              if (row.$1.isNotEmpty) Expanded(child: Text('"${row.$1}"', style: const TextStyle(fontSize: 13.5))) else const Spacer(),
              Text(row.$2, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
            ]),
          ),
        const Muted('Any order. Runs on the phone, no signal needed. "degrees" ignored · "point" = "." · "o" = 0. Truck times are not in voice command.', size: 12, top: 10),
      ]),
    ),
  ).then((_) => open = false));
  final words = await store.voice.listenCommand();
  final cmds = parseVoiceCommands(words ?? '');
  final lines = applyVoiceCommands(sample, cmds);
  await store.changed();
  results.value = lines;
  await Future<void>.delayed(Duration(milliseconds: lines.isEmpty ? 1400 : 1100));
  if (open) nav.pop();
}
