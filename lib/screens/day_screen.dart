import '../pickup/from_day.dart';
import '../pickup/hooks.dart';
import '../pickup/pickup_screen.dart' as pks;
import 'dart:async';

import 'package:flutter/material.dart';

import '../hub/field_hub.dart';
import '../hub/wo_autofill.dart';
import '../hub/work_orders.dart';
import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/hold_to_talk.dart';
import 'sample_screen.dart';

class DayScreen extends StatefulWidget {
  const DayScreen({super.key, required this.store, required this.day});
  final FieldStore store;
  final FieldDay day;

  @override
  State<DayScreen> createState() => _DayScreenState();
}

class _DayScreenState extends State<DayScreen> {
  String? _banner;

  FieldStore get store => widget.store;
  FieldDay get day => widget.day;

  Future<void> _sendDay() async {
    final todo = day.samples.where((s) => !s.isSentAndCurrent && s.hasAnyData).length;
    if (todo == 0 && !store.dayNotesNeedSend(day)) {
      toast(context, day.samples.isEmpty ? 'No samples yet.' : 'Everything on this day is already sent.');
      return;
    }
    final r = await store.sendDay(day);
    if (!mounted) return;
    setState(() => _banner = sendBanner(r));
  }

  /// Edit Date / Work Order: same dialog as New Date / Work Session. The WO
  /// may stay blank (Pending) until the real one is known.
  Future<void> _editDay() async {
    var date = day.date;
    var wo = day.woNumber;
    final ok = await showFieldDialog<bool>(
      context,
      (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          const Text('Edit Date / Work Order', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          LabeledField(
            key: const ValueKey('edit-day-date'),
            label: 'Date',
            value: mdy(date),
            onTap: () async {
              final d = await showDatePicker(context: ctx, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime(2100));
              if (d != null) setD(() => date = d);
            },
          ),
          LabeledField(key: const ValueKey('edit-day-wo'), label: 'Work order', value: wo, hint: 'Pending', autocorrect: false, capitalization: TextCapitalization.characters, onChanged: (v) => wo = v),
          Row(children: [
            Expanded(child: BigButton('Cancel', style: BtnStyle.outlineInk, onPressed: () => Navigator.pop(ctx, false))),
            const SizedBox(width: 10),
            Expanded(child: BigButton('Save', key: const ValueKey('edit-day-save'), onPressed: () => Navigator.pop(ctx, true))),
          ]),
        ]),
      ),
    );
    if (ok != true || !mounted) return;
    await store.editDay(day, date: date, woNumber: wo);
    // Anything already in Master goes again with the fixed date / WO.
    unawaited(store.retryOutbox());
  }

  /// 1.0.0+13: the day's Project box (Waiting on project). Type the project
  /// number, or Pick from Master. Once it matches Master the day links and the
  /// queue sends.
  Future<void> _editProject() async {
    final project = store.projectOfDay(day);
    if (project == null) return;
    var number = '';
    final ok = await showFieldDialog<bool>(
      context,
      (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          const Text('Project', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          LabeledField(key: const ValueKey('edit-day-project'), label: 'Project number', autocorrect: false, onChanged: (v) => number = v),
          BigButton('Pick from Master', key: const ValueKey('edit-day-project-pick'), style: BtnStyle.mint, onPressed: () async {
            if (!WorkOrderSource().signedIn) {
              toast(ctx, 'Sign in to Master in Settings first.');
              return;
            }
            final wo = await pickMasterWorkOrder(ctx);
            if (wo == null || !ctx.mounted) return;
            await store.enterProjectNumber(project, day, number: wo.projectNumber, hubProjectId: wo.projectId, workOrderId: wo.id, woNumber: wo.number, contractor: wo.contractor);
            if (ctx.mounted) Navigator.pop(ctx, false);
            unawaited(store.retryOutbox());
          }),
          Row(children: [
            Expanded(child: BigButton('Cancel', style: BtnStyle.outlineInk, onPressed: () => Navigator.pop(ctx, false))),
            const SizedBox(width: 10),
            Expanded(child: BigButton('Save', key: const ValueKey('edit-day-project-save'), onPressed: () => Navigator.pop(ctx, true))),
          ]),
        ]),
      ),
    );
    if (ok != true || !mounted || number.trim().isEmpty) return;
    await store.enterProjectNumber(project, day, number: number);
    // Matched in Master (same project number and date): the day links.
    await autoFillFromMaster(store);
    unawaited(store.retryOutbox());
  }

  /// Pickup Request from this day: choose which tests go on it (all by
  /// default), then open the pickup linked to this day and filled from them.
  Future<void> _pickup() async {
    final pickups = pickupHooks.store;
    final project = store.projectOfDay(day);
    if (pickups == null || project == null) return;
    final tests = [...day.samples]..sort((a, b) => a.number.compareTo(b.number));
    var chosen = tests;
    if (tests.isNotEmpty) {
      final on = {for (final t in tests) t.id};
      final ok = await showFieldDialog<bool>(
        context,
        (ctx) => StatefulBuilder(
          builder: (ctx, setD) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            const Text('Pickup Request', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Muted('Tests on this pickup', size: 15),
            for (final t in tests)
              CheckboxListTile(
                key: ValueKey('pickup-pick-${t.number}'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: on.contains(t.id),
                onChanged: (v) => setD(() => v == true ? on.add(t.id) : on.remove(t.id)),
                title: Text([t.name, if ((t.mix['mix_id'] ?? '').trim().isNotEmpty) t.mix['mix_id']!.trim(), if (t.truck.trim().isNotEmpty) 'Truck ${t.truck.trim()}'].join(' · '), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
            Row(children: [
              Expanded(child: BigButton('Cancel', style: BtnStyle.outlineInk, onPressed: () => Navigator.pop(ctx, false))),
              const SizedBox(width: 10),
              Expanded(child: BigButton('Open', key: const ValueKey('pickup-pick-go'), onPressed: () => on.isEmpty ? null : Navigator.pop(ctx, true))),
            ]),
          ]),
        ),
      );
      if (ok != true || !mounted) return;
      chosen = [for (final t in tests) if (on.contains(t.id)) t];
    }
    final pickup = await pickupFromDay(pickups, project, day, chosen);
    if (!mounted) return;
    await Navigator.of(context).push(fieldRoute(pks.PickupScreen(store: pickups, pickupId: pickup.id)));
  }

  @override
  Widget build(BuildContext context) {
    final project = store.projectOfDay(day);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final samples = [...day.samples]..sort((a, b) => b.number.compareTo(a.number));
        return FieldPage(children: [
          TopBar(title: dayTitle(project, day), subtitle: [woHeadline(dayWoLabel(day)), project?.name.trim() ?? ''].where((x) => x.isNotEmpty).join(' · ')),
          // Tap either one to fix the date or type the work order in.
          Pair(
            LabeledField(key: const ValueKey('day-edit-date'), label: 'Date', value: mdy(day.date), onTap: _editDay),
            LabeledField(key: const ValueKey('day-edit-wo'), label: 'Work order', value: woShown(day.woNumber), onTap: _editDay),
          ),
          if (project != null && project.number.trim().isEmpty && (project.hubProjectId ?? '').isEmpty)
            LabeledField(key: const ValueKey('day-edit-project'), label: 'Project', value: 'Waiting on project', onTap: _editProject),
          const SizedBox(height: 12),
          for (final s in samples)
            ListRow(
              key: ValueKey('day-sample-${s.number}'),
              title: s.name,
              lines: [sampleRowSubtitle(s)],
              badge: store.needsAttention('sample', s.id)
                  ? const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Text('Master refused it. Will retry', style: TextStyle(color: MerkColors.ink, fontSize: 12, fontWeight: FontWeight.w700)),
                    )
                  : store.needsWorkOrder('sample', s.id)
                  ? const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Text('Needs a Master work order', style: TextStyle(color: MerkColors.ink, fontSize: 12, fontWeight: FontWeight.w700)),
                    )
                  : s.isSentAndCurrent
                  ? Container(
                      margin: const EdgeInsets.symmetric(horizontal: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(color: MerkColors.mintButton, borderRadius: BorderRadius.circular(8)),
                      child: const Text('Sent ✓', style: TextStyle(color: MerkColors.accent, fontSize: 12, fontWeight: FontWeight.w700)),
                    )
                  : const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Text('Not sent', style: TextStyle(color: MerkColors.muted, fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
              onTap: () => Navigator.of(context).push(fieldRoute(SampleScreen(store: store, day: day, sample: s))),
            ),
          BigButton('New Sample', key: const ValueKey('day-new-sample'), onPressed: () async {
            final s = await store.addSample(day);
            if (context.mounted) Navigator.of(context).push(fieldRoute(SampleScreen(store: store, day: day, sample: s)));
          }),
          BigButton('Day Notes', key: const ValueKey('day-notes'), style: BtnStyle.mint, onPressed: () {
            Navigator.of(context).push(fieldRoute(DayNotesScreen(store: store, day: day)));
          }),
          if (pickupHooks.store != null) BigButton('Pickup Request', key: const ValueKey('day-pickup'), style: BtnStyle.mint, onPressed: _pickup),
          BigButton('Send to Master', key: const ValueKey('day-send'), style: BtnStyle.slate, busy: store.sending, onPressed: _sendDay),
          // r3: a refused hub delete holds the day's sends; said on the same banner.
          if (_banner != null || store.dayDeleteRefused(day))
            Banner2([
              if (_banner != null && _banner != heldForDeleteMessage) _banner!,
              if (store.dayDeleteRefused(day)) heldForDeleteMessage,
            ].join(' ')),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('day-recently-deleted'),
              onPressed: () => Navigator.of(context).push(fieldRoute(RecentlyDeletedSamplesScreen(store: store, day: day))),
              child: Text(
                day.deletedSamples.isEmpty ? 'Recently Deleted' : 'Recently Deleted (${day.deletedSamples.length})',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: MerkColors.accent),
              ),
            ),
          ),
        ]);
      },
    );
  }
}

String sendBanner(SendOutcome r) {
  // Always say what went, what waits and what failed (never hide a part).
  final parts = <String>[];
  if (r.error == null && r.sent == 1 && !r.notesSent && r.skipped == 0) return 'Sent to Master.';
  if (r.sent > 0) parts.add(r.sent == 1 ? 'Sent 1 sample to Master.' : 'Sent ${r.sent} samples to Master.');
  if (r.notesSent) parts.add(r.sent == 0 ? 'Sent Day Notes to Master.' : 'Day Notes sent.');
  if (r.skipped > 0) parts.add('${r.skipped} already sent, skipped.');
  final e = r.error;
  if (e != null) {
    if (e.detail == waitingOnProjectDetail) {
      parts.add(waitingOnProjectMessage);
    } else if (e.reason == SendFail.signIn && r.queued > 0) {
      parts.add('Sign in to Master in Settings. Saved and will send after you sign in.');
    } else if (e.reason == SendFail.offline) {
      parts.add(e.message);
    } else {
      if (r.failed > 1) parts.add('${r.failed} samples not sent.');
      parts.add(e.message);
    }
  }
  if (parts.isEmpty) return r.sent == 0 ? 'Nothing new to send.' : 'Sent to Master.';
  return parts.join(' ');
}

class Banner2 extends StatelessWidget {
  const Banner2(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('send-banner'),
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: MerkColors.slate, borderRadius: BorderRadius.circular(12)),
        child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 14)),
      );
}

class DayNotesScreen extends StatefulWidget {
  const DayNotesScreen({super.key, required this.store, required this.day});
  final FieldStore store;
  final FieldDay day;
  @override
  State<DayNotesScreen> createState() => _DayNotesScreenState();
}

class _DayNotesScreenState extends State<DayNotesScreen> {
  late String _text = widget.day.notes;
  int _rev = 0;

  @override
  Widget build(BuildContext context) {
    final d = widget.day;
    final project = widget.store.projectOfDay(d);
    return FieldPage(children: [
      TopBar(title: 'Day Notes', subtitle: [mdy(d.date), if (isValidWo(d.woNumber)) normalizeWo(d.woNumber), project?.name ?? ''].where((x) => x.isNotEmpty).join(' · ')),
      LabeledField(
        key: ValueKey('day-notes-text-$_rev'),
        label: 'Notes for this day',
        value: _text,
        tall: true,
        minLines: 9,
        onChanged: (v) {
          // Saved as you type, so backing out never loses a note.
          _text = v;
          d.notes = v.trim();
          widget.store.changed();
        },
      ),
      HoldToTalkButton(
        voice: widget.store.voice,
        onWords: (w) {
          setState(() {
            _text = _text.trim().isEmpty ? w : '${_text.trimRight()} $w';
            _rev++;
          });
          d.notes = _text.trim();
          widget.store.changed();
        },
      ),
      BigButton('Save', key: const ValueKey('day-notes-save'), onPressed: () async {
        FocusManager.instance.primaryFocus?.unfocus();
        d.notes = _text.trim();
        await widget.store.changed();
        if (context.mounted) Navigator.of(context).pop();
      }),
    ]);
  }
}

/// The day's Recently Deleted samples: Restore, or Delete forever.
class RecentlyDeletedSamplesScreen extends StatelessWidget {
  const RecentlyDeletedSamplesScreen({super.key, required this.store, required this.day});
  final FieldStore store;
  final FieldDay day;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final list = [...day.deletedSamples];
        return FieldPage(children: [
          TopBar(title: 'Recently Deleted', subtitle: [mdy(day.date), if (isValidWo(day.woNumber)) normalizeWo(day.woNumber)].join(' · ')),
          if (list.isEmpty) const Muted('Nothing in Recently Deleted.', size: 17, top: 20),
          for (final s in list)
            FieldCard(key: ValueKey('deleted-${s.number}'), children: [
              const SizedBox(height: 8),
              Text(s.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              Muted([sampleRowSubtitle(s), if (s.sentAt != null) 'In Master'].join(' · '), size: 15),
              Wrap(spacing: 8, children: [
                TextButton(
                  key: ValueKey('restore-${s.number}'),
                  onPressed: () async {
                    await store.restoreSample(day, s);
                    if (context.mounted) toast(context, 'Restored ${s.name}.');
                  },
                  child: const Text('Restore', style: TextStyle(fontWeight: FontWeight.w700, color: MerkColors.accent)),
                ),
                TextButton(
                  key: ValueKey('forever-${s.number}'),
                  onPressed: () async {
                    final ok = await confirm(context,
                        title: 'Delete ${s.name} forever?',
                        body: s.sentAt != null ? 'It is also removed from Master and Review. This cannot be undone.' : 'This cannot be undone.');
                    if (!ok) return;
                    final r = await store.deleteSample(day, s);
                    final t = permanentDeleteToast(r);
                    if (t != null && context.mounted) toast(context, t);
                  },
                  child: const Text('Delete forever', style: TextStyle(fontWeight: FontWeight.w700, color: MerkColors.ink)),
                ),
              ]),
            ]),
        ]);
      },
    );
  }
}

/// Toast for a permanent delete that is waiting on signal or sign-in.
String? permanentDeleteToast(SendOutcome r) {
  if (r.queued == 0) return null;
  return r.error?.reason == SendFail.signIn
      ? 'Deleted. Sign in to Master in Settings to remove it from Master.'
      : 'Deleted. Will remove it from Master when signal returns.';
}
