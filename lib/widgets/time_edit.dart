import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../theme.dart';
import 'common.dart';

class TimeEditResult {
  const TimeEditResult(this.value);
  /// Null = cleared.
  final DateTime? value;
}

/// "Edit time · Placed": Hour, Minute, AM/PM and Date as typed numbers.
Future<TimeEditResult?> editTimeDialog(BuildContext context, {required String label, DateTime? initial, required DateTime day}) {
  final base = initial ?? DateTime.now();
  var h12 = base.hour % 12 == 0 ? 12 : base.hour % 12;
  final hour = TextEditingController(text: initial == null ? '' : '$h12');
  final minute = TextEditingController(text: initial == null ? '' : base.minute.toString().padLeft(2, '0'));
  final date = TextEditingController(text: mdy(initial ?? DateTime(day.year, day.month, day.day)));
  var pm = (initial ?? DateTime.now()).hour >= 12;
  String? err;

  Widget box(String l, TextEditingController c, {Key? key, int max = 2, bool isDate = false}) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(2, 8, 2, 5), child: Text(l, style: const TextStyle(fontSize: 13, color: MerkColors.muted))),
        TextField(
          key: key,
          controller: c,
          keyboardType: isDate ? TextInputType.datetime : TextInputType.number,
          inputFormatters: isDate ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9/]')), LengthLimitingTextInputFormatter(10)] : [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(max)],
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => FocusManager.instance.primaryFocus?.unfocus(),
          style: const TextStyle(fontSize: 17, color: MerkColors.ink, height: 1.2),
          decoration: merkInputDecoration().copyWith(isDense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14.5)),
        ),
      ]);

  return showFieldDialog<TimeEditResult>(
    context,
    (ctx) => StatefulBuilder(
      builder: (ctx, setD) {
        Widget ap(String t, bool on) => Expanded(
              child: GestureDetector(
                key: ValueKey('ampm-$t'),
                onTap: () => setD(() => pm = t == 'PM'),
                child: Container(
                  height: 50,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: on ? MerkColors.accent : Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: on ? null : Border.all(color: MerkColors.outline, width: 1.5),
                  ),
                  child: Text(t, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: on ? Colors.white : MerkColors.ink)),
                ),
              ),
            );
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text('Edit time · $label', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const Padding(padding: EdgeInsets.only(top: 4, bottom: 4), child: Text('Type the numbers. No wheel.', style: TextStyle(color: MerkColors.muted, fontSize: 14))),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(flex: 10, child: box('Hour', hour, key: const ValueKey('edit-hour'))),
            const SizedBox(width: 10),
            Expanded(flex: 10, child: box('Minute', minute, key: const ValueKey('edit-minute'))),
            const SizedBox(width: 10),
            Expanded(flex: 13, child: Row(children: [ap('AM', !pm), const SizedBox(width: 4), ap('PM', pm)])),
          ]),
          box('Date', date, key: const ValueKey('edit-date'), isDate: true),
          if (err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err!, style: const TextStyle(color: MerkColors.fail))),
          Row(children: [
            Expanded(child: BigButton('Clear', key: const ValueKey('edit-clear'), style: BtnStyle.outlineInk, onPressed: () => Navigator.pop(ctx, const TimeEditResult(null)))),
            const SizedBox(width: 10),
            Expanded(
              child: BigButton('Save', key: const ValueKey('edit-save'), onPressed: () {
                final h = int.tryParse(hour.text);
                final m = int.tryParse(minute.text.isEmpty ? '0' : minute.text);
                final d = parseMdy(date.text);
                if (h == null || h < 1 || h > 12 || m == null || m > 59 || d == null) {
                  setD(() => err = 'Type an hour 1-12, minutes 0-59 and a date like ${mdy(day)}.');
                  return;
                }
                var hh = h % 12;
                if (pm) hh += 12;
                Navigator.pop(ctx, TimeEditResult(DateTime(d.year, d.month, d.day, hh, m)));
              }),
            ),
          ]),
        ]);
      },
    ),
  );
}

/// 11/28/26 or 11/28/2026.
DateTime? parseMdy(String t) {
  final m = RegExp(r'^\s*(\d{1,2})/(\d{1,2})/(\d{2}|\d{4})\s*$').firstMatch(t);
  if (m == null) return null;
  final mo = int.parse(m[1]!), d = int.parse(m[2]!);
  var y = int.parse(m[3]!);
  if (y < 100) y += 2000;
  if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
  final dt = DateTime(y, mo, d);
  if (dt.month != mo) return null;
  return dt;
}
