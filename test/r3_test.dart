// r3 (Dec 10, Baily r2 re-audit): a date-only edit or a plain Save on a day
// stored as "W01-…" keeps the Master link and the stored WO text; auto-fill
// never writes over a real WO typed while it was running.
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(FieldStore, FieldProject, FieldDay)> day() async {
    final store = testStore(hub: FakeHub());
    final p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: '26-0412');
    store.projects = [p];
    final d = await store.addDay(p, date: DateTime(2026, 12, 10));
    return (store, p, d);
  }

  for (final stored in ['W01-26-31540', 'wo1-26-31540']) {
    test('probe C: date-only edit on a day stored as "$stored" keeps the link and the text', () async {
      final (store, _, d) = await day();
      d
        ..workOrderId = 'wo-a'
        ..woNumber = stored;
      await store.editDay(d, date: DateTime(2026, 12, 11), woNumber: normalizeWo(stored));
      expect(d.workOrderId, 'wo-a');
      expect(d.woNumber, stored);
      expect(d.date, DateTime(2026, 12, 11));
    });

    test('probe C2: Save with no change on a day stored as "$stored" changes nothing', () async {
      final (store, _, d) = await day();
      d
        ..workOrderId = 'wo-a'
        ..woNumber = stored;
      await store.editDay(d, date: d.date, woNumber: normalizeWo(stored));
      expect(d.workOrderId, 'wo-a');
      expect(d.woNumber, stored);
      expect(store.outbox, isEmpty);
    });
  }

  test('1.0.0+13: a real WO change on a "W01-" day keeps the link and stores the new WO', () async {
    final (store, _, d) = await day();
    d
      ..workOrderId = 'wo-a'
      ..woNumber = 'W01-26-31540';
    await store.editDay(d, date: d.date, woNumber: 'WO1-26-31541');
    expect(d.workOrderId, 'wo-a');
    expect(d.woNumber, 'WO1-26-31541');
  });

  test('auto-fill never writes over a real WO typed while it was running', () async {
    final (store, p, d) = await day();
    d.woNumber = 'WO3-26-03999';
    await store.fillDayFromMaster(p, d, workOrderId: 'wo-a', woNumber: 'WO3-26-03715');
    expect(d.workOrderId, isNull);
    expect(d.woNumber, 'WO3-26-03999');
  });
}
