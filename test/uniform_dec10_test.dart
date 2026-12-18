// Dec 10 uniformity: a day may start with no WO (Pending); a Pending day
// fills in by itself once its work order is in Master (one match only).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/hub/wo_autofill.dart';
import 'package:merk_field/hub/work_orders.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/screens/home_screen.dart';
import 'package:merk_field/screens/projects_screen.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

class _Src extends WorkOrderSource {
  _Src(this.wos, {this.on = true});
  final List<MasterWorkOrder> wos;
  final bool on;
  int pulls = 0;
  @override
  bool get signedIn => on;
  @override
  Future<List<MasterWorkOrder>> list() async {
    pulls++;
    return wos;
  }
}

MasterWorkOrder _wo(String id, String number, {String project = '26-0412', DateTime? date}) =>
    MasterWorkOrder(id: id, number: number, projectId: 'hub-prado', projectNumber: project, projectName: 'Prado Dam Spillway', workDate: date ?? DateTime(2026, 12, 10), contractor: 'Ortiz Concrete');

Future<FieldSample> _sample(FieldStore store, FieldDay d) async {
  final s = await store.addSample(d);
  s.truck = '12';
  s.results[ResultField.slump] = '4.0';
  await store.changed();
  return s;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('New Date / Work Session with no WO', () {
    testWidgets('Save works with the WO blank and the day shows WO Pending', (tester) async {
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final store = testStore();
      final p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: '26-0412');
      store.projects = [p];
      await tester.pumpWidget(MaterialApp(theme: merkTheme(), home: ProjectDaysScreen(store: store, project: p)));
      await tester.tap(find.byKey(const ValueKey('days-new')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('day-save')));
      await tester.pumpAndSettle();
      expect(p.days, hasLength(1));
      expect(p.days.single.woNumber, '');
      expect(dayAwaitsWo(p.days.single), isTrue);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      expect(find.textContaining('WO Pending · 0 samples'), findsOneWidget);
    });

    test('a Pending day sends nothing to Master and keeps it waiting', () async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: '26-0412');
      store.projects = [p];
      final d = await store.addDay(p, date: DateTime(2026, 12, 10));
      final s = await _sample(store, d);
      final r = await store.sendSample(s);
      expect(r.error?.reason, SendFail.noWorkOrder);
      expect(hub.writes, isEmpty);
    });
  });

  group('auto-fill a Pending day from Master', () {
    late FieldStore store;
    late FakeHub hub;
    late FieldProject p;
    late FieldDay d;
    late Directory docs;
    setUp(() async {
      docs = Directory.systemTemp.createTempSync('autofill');
      hub = FakeHub();
      store = testStore(hub: hub, docs: docs);
      p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: '26-0412');
      store.projects = [p];
      d = await store.addDay(p, date: DateTime(2026, 12, 10));
    });

    test('one match: filled like Pick from Master, sends once, survives a restart', () async {
      final s = await _sample(store, d);
      expect((await store.sendSample(s)).error?.reason, SendFail.noWorkOrder);
      final src = _Src([_wo('wo-3715', 'WO3-26-03715'), _wo('wo-other', 'WO3-26-03716', date: DateTime(2026, 12, 9))]);
      expect(await autoFillFromMaster(store, source: src), 1);
      expect(d.workOrderId, 'wo-3715');
      expect(d.woNumber, 'WO3-26-03715');
      expect(d.contractor, 'Ortiz Concrete');
      expect(p.hubProjectId, 'hub-prado');
      expect(woHeadline(dayWoLabel(d)), 'WO3-26-03715');
      await store.sendSample(s);
      await store.sendSample(s);
      expect(hub.count('concrete_sample'), 1, reason: 'no duplicate');
      expect(hub.rows['concrete_sample|${s.id}']!.details['work_order_number'], 'WO3-26-03715');
      final again = testStore(hub: hub, docs: docs);
      await again.load();
      final d2 = again.projects.single.days.single;
      expect(d2.workOrderId, d.workOrderId);
      expect(d2.woNumber, 'WO3-26-03715');
      expect(d2.samples.single.isSentAndCurrent, isTrue);
    });

    test('no match: stays Pending', () async {
      final src = _Src([_wo('wo-a', 'WO3-26-03715', project: '26-0388'), _wo('wo-b', 'WO3-26-03716', date: DateTime(2026, 12, 11))]);
      expect(await autoFillFromMaster(store, source: src), 0);
      expect(d.workOrderId, isNull);
      expect(dayWoLabel(d), 'Pending');
    });

    test('two matches: never guesses, stays Pending', () async {
      final src = _Src([_wo('wo-a', 'WO3-26-03715'), _wo('wo-b', 'WO3-26-03716')]);
      expect(await autoFillFromMaster(store, source: src), 0);
      expect(d.workOrderId, isNull);
      expect(d.woNumber, '');
    });

    test('two Pending days on the same date: neither is guessed', () async {
      await store.addDay(p, date: DateTime(2026, 12, 10));
      expect(await autoFillFromMaster(store, source: _Src([_wo('wo-a', 'WO3-26-03715')])), 0);
      expect(p.days.every((x) => x.workOrderId == null), isTrue);
    });

    test('a day with a WO already, or a work order another day uses, is left alone', () async {
      final typed = await store.addDay(p, date: DateTime(2026, 12, 10), woNumber: 'WO3-26-03800');
      final other = await store.addDay(p, date: DateTime(2026, 12, 10), workOrderId: 'wo-a');
      expect(await autoFillFromMaster(store, source: _Src([_wo('wo-a', 'WO3-26-03715')])), 0);
      expect(typed.workOrderId, isNull);
      expect(typed.woNumber, 'WO3-26-03800');
      expect(other.workOrderId, 'wo-a');
      expect(d.workOrderId, isNull);
    });

    test('signed out or nothing Pending: Master is not asked', () async {
      final off = _Src([_wo('wo-a', 'WO3-26-03715')], on: false);
      expect(await autoFillFromMaster(store, source: off), 0);
      expect(off.pulls, 0);
      d.woNumber = 'WO3-26-03700';
      final on = _Src([_wo('wo-a', 'WO3-26-03715')]);
      expect(await autoFillFromMaster(store, source: on), 0);
      expect(on.pulls, 0);
    });

    test('Pick from Master on the home screen lands on the Pending day, not a second day', () async {
      final w = _wo('wo-3715', 'WO3-26-03715');
      await autoFillPendingDays(store, [w]);
      final picked = await openWorkOrderDay(store, w);
      expect(identical(picked, d), isTrue);
      expect(p.days, hasLength(1));
      expect(d.woNumber, 'WO3-26-03715');
    });

    test('a non-WO number from Master links the day but the WO field stays Pending', () async {
      expect(await autoFillFromMaster(store, source: _Src([_wo('wo-d', '121026-004')])), 1);
      expect(d.workOrderId, 'wo-d');
      expect(d.woNumber, '');
      expect(woShown(d.woNumber), 'Pending');
    });
  });

  test('Edit Date / Work Order re-queues a sent sample and Master gets the new WO on the same row', () async {
    // 1.0.0+13: the link is kept; the linked record was Pending, so it takes the new WO.
    final hub = FakeHub()..woRecords['wo-3715'] = '';
    final store = testStore(hub: hub);
    final p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: '26-0412');
    store.projects = [p];
    final d = await store.addDay(p, date: DateTime(2026, 12, 10), woNumber: 'WO3-26-03715', workOrderId: 'wo-3715');
    final s = await _sample(store, d);
    await store.sendSample(s);
    final inserts = hub.inserts;
    await store.editDay(d, date: DateTime(2026, 12, 11), woNumber: 'WO3-26-03720');
    expect(store.outbox.any((o) => o.kind == 'sample' && o.id == s.id), isTrue);
    await store.retryOutbox();
    expect(hub.inserts, inserts, reason: 'same rows, no second copy');
    expect(hub.count('concrete_sample'), 1);
    expect(hub.rows['concrete_sample|${s.id}']!.details['work_order_number'], 'WO3-26-03720');
    expect(d.workOrderId, isNotNull, reason: '1.0.0+13: the link is kept');
  });

  // 1.0.0+18 r2 (BeeBoop under Chris, Dec 16): the hold test that was here is
  // replaced (approved hold-test edit): a different real WO never holds.
  test('1.0.0+18 r2: a linked record that already has a different real WO no longer stops the send', () async {
    final hub = FakeHub()..woRecords['wo-3715'] = 'WO3-26-03715';
    final store = testStore(hub: hub);
    final p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: '26-0412');
    store.projects = [p];
    final d = await store.addDay(p, date: DateTime(2026, 12, 10), woNumber: 'WO3-26-03715', workOrderId: 'wo-3715');
    final s = await _sample(store, d);
    await store.editDay(d, date: d.date, woNumber: 'WO3-26-03720');
    expect(d.workOrderId, 'wo-3715');
    final r = await store.sendSample(s);
    expect(r.error, isNull);
    expect(hub.writes, isNotEmpty);
    expect(hub.woRecords['wo-3715'], 'WO3-26-03715', reason: 'the record keeps its WO');
    expect(d.woNumber, 'WO3-26-03720', reason: 'the typed WO stays as typed');
  });
}
