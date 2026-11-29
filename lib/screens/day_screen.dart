import 'package:flutter/material.dart';

import '../hub/field_hub.dart';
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

  @override
  Widget build(BuildContext context) {
    final project = store.projectOfDay(day);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final samples = [...day.samples]..sort((a, b) => b.number.compareTo(a.number));
        return FieldPage(children: [
          TopBar(title: mdy(day.date), subtitle: [if (day.woNumber.isNotEmpty) 'WO ${day.woNumber}', project?.displayName ?? ''].where((x) => x.isNotEmpty).join(' · ')),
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
          BigButton('Send to Master', key: const ValueKey('day-send'), style: BtnStyle.slate, busy: store.sending, onPressed: _sendDay),
          if (_banner != null) Banner2(_banner!),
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
    if (e.reason == SendFail.signIn && r.queued > 0) {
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
      TopBar(title: 'Day Notes', subtitle: [mdy(d.date), if (d.woNumber.isNotEmpty) 'WO ${d.woNumber}', project?.name ?? ''].where((x) => x.isNotEmpty).join(' · ')),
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
          TopBar(title: 'Recently Deleted', subtitle: [mdy(day.date), if (day.woNumber.isNotEmpty) 'WO ${day.woNumber}'].join(' · ')),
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
