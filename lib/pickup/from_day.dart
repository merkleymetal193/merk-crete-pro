import '../models.dart';
import '../test_info.dart';
import 'models.dart' as pk;
import 'store.dart';

/// Pickup Request opened from a tested day: the pickup is linked to that day
/// and filled from it with the pickup form's own fields (job site, project
/// number, work order, date, and one sample per chosen test with its mix,
/// specimens, set ID and cast time). Same day and same tests again opens the
/// pickup already made, never a second copy.
Future<pk.Pickup> pickupFromDay(PickupStore pickups, FieldProject project, FieldDay day, List<FieldSample> chosen) async {
  final tests = [...chosen]..sort((a, b) => a.number.compareTo(b.number));
  final ids = {for (final s in tests) s.id};
  for (final p in pickups.pickups) {
    // A day with no tests yet keeps one pickup: tapping again opens it
    // (the pickup screen may have added a blank line to it) instead of
    // making another empty one.
    if (tests.isEmpty && p.dayId == day.id && !p.isDeleted && p.samples.every((s) => s.testId.isEmpty)) return p;
    if (p.dayId == day.id && !p.isDeleted && p.samples.length == ids.length && p.samples.every((s) => ids.contains(s.testId))) {
      // 1.0.0+18: a pickup made before carries each test's own actual cast.
      if (refreshPickupCasts(p, day)) await pickups.updatePickup(p);
      return p;
    }
  }
  final pj = _pickupProject(pickups, project) ?? await pickups.addProject(name: project.displayName, number: project.number);
  final pickup = await pickups.addPickup(pj);
  pickup
    ..dayId = day.id
    ..jobSite = project.displayName
    ..date = DateTime(day.date.year, day.date.month, day.date.day)
    ..workOrder = _wos(day, tests);
  if (tests.isNotEmpty) {
    var i = 0;
    pickup.samples = [
      for (final s in tests)
        pk.Sample(
          id: '${pk.newId()}-${i++}',
          mixId: (s.mix['mix_id'] ?? '').trim(),
          sets: 1,
          perSet: s.breaks.isEmpty ? null : s.breaks.length,
          castAt: effectiveCastAt(s),
          testId: s.id,
          setId: effectiveInfo(s, 'field_sample_id', day: day),
        ),
    ];
  }
  await pickups.updatePickup(pickup);
  return pickup;
}

/// 1.0.0+18 (Chris, Dec 16 8:48 AM: "just write the details ... We don't
/// police just report"): each pickup line made from a test carries that
/// test's own actual cast date and time (effectiveCastAt: the calendar day it
/// happened; blank when the test has no Specimens cast). Only a line that
/// still holds what the app copied (the saved cast stamp, or the Sampled time
/// an older build put there when the cast was blank) is changed; a blank line
/// or a cast time typed on the pickup is left as it is. True when a line
/// changed.
bool refreshPickupCasts(pk.Pickup pickup, FieldDay day) {
  var changed = false;
  for (final line in pickup.samples) {
    final c = line.castAt;
    if (c == null || line.testId.isEmpty) continue;
    final t = day.samples.where((x) => x.id == line.testId).firstOrNull;
    if (t == null) continue;
    final actual = effectiveCastAt(t);
    if (c == actual) continue;
    final stamp = t.times[TruckTime.cast];
    final copied = c == stamp || c == t.times[TruckTime.sampled];
    if (!copied) continue;
    line.castAt = actual;
    changed = true;
  }
  return changed;
}

/// The typed WO(s) the chosen tests go under; empty (Pending) when none yet.
String _wos(FieldDay day, List<FieldSample> tests) {
  final out = <String>[];
  for (final s in tests) {
    final w = sampleWo(day, s);
    if (w.isNotEmpty && !out.contains(w)) out.add(w);
  }
  if (tests.isEmpty && isValidWo(day.woNumber)) out.add(normalizeWo(day.woNumber));
  return out.join(', ');
}

pk.Project? _pickupProject(PickupStore pickups, FieldProject project) {
  final num = project.number.trim().toLowerCase();
  final name = project.displayName.trim().toLowerCase();
  for (final x in pickups.activeProjects) {
    final xn = x.number.trim().toLowerCase();
    if (num.isNotEmpty && xn == num) return x;
    if (x.name.trim().toLowerCase() == name && (num.isEmpty || xn.isEmpty)) return x;
  }
  return null;
}
