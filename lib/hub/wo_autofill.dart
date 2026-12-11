import 'dart:async';

import '../models.dart';
import '../store.dart';
import 'work_orders.dart';

/// A day that says WO Pending and has no Master work order picked yet.
bool dayAwaitsWo(FieldDay d) => d.workOrderId == null && !isValidWo(d.woNumber);

/// Project numbers match the same way everywhere (auto-fill and Pick from
/// Master): trimmed, any case, inner spaces and dashes ignored, so
/// "26-0412", "26 0412" and "260412" are one project.
String projectKey(String number) => number.trim().toLowerCase().replaceAll(RegExp(r'[\s-]'), '');
bool sameProjectNumber(String a, String b) => projectKey(a).isNotEmpty && projectKey(a) == projectKey(b);

bool _sameDate(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// The one Master work order for a Pending day: same project number and the
/// same date. None, or more than one, gives null: the day stays Pending and
/// the inspector picks from Master by hand. A work order another day of this
/// project already uses is never offered again.
MasterWorkOrder? autoFillMatch(FieldProject p, FieldDay d, List<MasterWorkOrder> wos) {
  if (projectKey(p.number).isEmpty || !dayAwaitsWo(d)) return null;
  final used = {for (final o in p.days) if (o.workOrderId != null) o.workOrderId!};
  final hits = [
    for (final w in wos)
      if (sameProjectNumber(w.projectNumber, p.number) && w.workDate != null && _sameDate(w.workDate!, d.date) && !used.contains(w.id)) w,
  ];
  return hits.length == 1 ? hits.first : null;
}

/// Fills every Pending day that has exactly one match in [wos] (same effect
/// as Pick from Master, so the next send resolves). Two Pending days that
/// match the same work order are both left Pending. Returns how many filled.
Future<int> autoFillPendingDays(FieldStore store, List<MasterWorkOrder> wos) async {
  final picks = <FieldDay, MasterWorkOrder>{};
  final claimed = <String, int>{};
  for (final p in store.activeProjects) {
    for (final d in p.days) {
      final w = autoFillMatch(p, d, wos);
      if (w == null) continue;
      picks[d] = w;
      claimed[w.id] = (claimed[w.id] ?? 0) + 1;
    }
  }
  var n = 0;
  for (final p in store.activeProjects) {
    for (final d in [...p.days]) {
      final w = picks[d];
      if (w == null || claimed[w.id] != 1) continue;
      await store.fillDayFromMaster(p, d, workOrderId: w.id, woNumber: w.number, hubProjectId: w.projectId, contractor: w.contractor);
      n++;
    }
  }
  return n;
}

/// Pulls Master work orders (read only) and fills Pending days. Quiet when
/// signed out or offline: the days simply stay Pending.
Future<int> autoFillFromMaster(FieldStore store, {WorkOrderSource? source}) async {
  final src = source ?? WorkOrderSource();
  if (!src.signedIn) return 0;
  final anyPending = store.activeProjects.any((p) => p.days.any(dayAwaitsWo));
  if (!anyPending) return 0;
  try {
    final n = await autoFillPendingDays(store, await src.list());
    if (n > 0) unawaited(store.retryOutbox());
    return n;
  } catch (_) {
    return 0;
  }
}
