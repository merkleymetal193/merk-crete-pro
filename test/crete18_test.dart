// 1.0.0+18 (Patch, Dec 16): Chris's Dec 16 fixes, each with a test that goes
// red when the behavior is removed (GR-7). Real gateway over the fake HTTP hub
// (no hub contact), plus the real Dec 11 SR 57-60 night values.
// Also the no-hold replacements Chris approved for tests that locked in a send
// hold ("any app that needs this fix is approved"): build13 Fix 2 (Waiting on
// project, 3 tests), crete16 Fix 1 pickup hold, r5 S1 (2), r7 (1), r8 (6).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/from_day.dart';
import 'package:merk_field/pickup/hooks.dart';
import 'package:merk_field/pickup/models.dart' as pm;
import 'package:merk_field/pickup/store.dart';
import 'package:merk_field/remote/remote_service.dart';
import 'package:merk_field/report.dart';
import 'package:merk_field/screens/projects_screen.dart';
import 'package:merk_field/screens/sample_screen.dart';
import 'package:merk_field/screens/test_info_screen.dart';
import 'package:merk_field/send_wo.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/theme.dart';
import 'package:merk_field/voice/voice_engine.dart';
import 'package:merk_field/wiring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'http_fake_hub.dart';
import 'support.dart';

const _wo = {'id': 'wo-31678', 'project_id': 'pr-57', 'wo_number': 'WO1-26-31678', 'work_date': '2026-12-11'};
const _a = {'id': 'wo-a', 'project_id': 'pr-a', 'wo_number': 'WO3-26-03715'};
const _b = {'id': 'wo-b', 'project_id': 'pr-b', 'wo_number': 'WO3-26-03716'};
const _c = {'id': 'wo-c', 'project_id': 'pr-c', 'wo_number': 'WO3-26-03717'};

// Real Dec 11 SR 57-60 night values (hub-dec13.json).
FieldSample _s1() => FieldSample(id: 'hp02pfoa1o4', number: 1)
  ..truck = '1963'
  ..times[TruckTime.placed] = DateTime(2026, 12, 11, 23, 20)
  ..times[TruckTime.sampled] = DateTime(2026, 12, 11, 23, 26, 19, 399, 415)
  ..times[TruckTime.cast] = DateTime(2026, 12, 12, 23, 35); // typed across midnight, saved 12/12
FieldSample _s3() => FieldSample(id: 'hp0f9ulwhzh', number: 3)
  ..truck = '1916'
  ..times[TruckTime.arrived] = DateTime(2026, 12, 12, 5, 16, 59, 677)
  ..times[TruckTime.placed] = DateTime(2026, 12, 12, 5, 24)
  ..times[TruckTime.sampled] = DateTime(2026, 12, 12, 5, 31, 50, 175, 348); // Specimens cast never stamped

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => pickupHooks.store = null);

  Future<(FieldStore, HttpFakeHub)> gw(List<Map<String, dynamic>>? wos) async {
    final hub = HttpFakeHub()..workOrders = wos == null ? null : [for (final w in wos) Map<String, dynamic>.of(w)];
    final c = hub.newClient();
    await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
    final store = FieldStore(hub: SupabaseHubGateway(client: c), documentsDir: Directory.systemTemp.createTempSync('crete18'), remote: RemoteService(), voice: VoiceEngine());
    return (store, hub);
  }

  List<Map<String, dynamic>> rows(HttpFakeHub h, String type) => [for (final t in h.tests) if (t['record_type'] == type) t];
  List pickupKeys(HttpFakeHub h) => [for (final r in rows(h, 'pickup_request')) (r['details'] as Map)['test_key']];
  final proj = pm.Project(id: 'pp1', name: 'Grand Ave night pour');

  // ---------------------------------------------------------------- item 1
  group('Item 1: send everything with no WO, no Master record, no project', () {
    Future<(FieldStore, HttpFakeHub, FieldProject, FieldDay)> waiting() async {
      final (store, hub) = await gw([]);
      final p = await store.addProject(name: 'Grand Ave night pour');
      final d = await store.addDay(p, date: DateTime(2026, 12, 11));
      return (store, hub, p, d);
    }

    test('replaces build13 Fix 2 hold: a Waiting-on-project day sends the sample and notes now, unlinked; nothing waits', () async {
      final (store, hub, p, d) = await waiting();
      expect(waitingOnProject(p, d), isTrue);
      final s1 = await store.addSample(d);
      s1.truck = '21';
      d.notes = 'Night pour, east lane.';
      final r1 = await store.sendSample(s1);
      expect(r1.error, isNull);
      expect(r1.sent, 1);
      expect(rows(hub, 'concrete_sample').single['project_id'], isNull);
      expect(rows(hub, 'concrete_sample').single['work_order_id'], isNull);
      expect(rows(hub, 'concrete_sample_review'), hasLength(1));
      expect(rows(hub, 'field_day_notes'), hasLength(1));
      expect(store.outbox, isEmpty);
      expect(waitingProjectLine(store, p), 'Waiting on project · 12/11/26 · 1 sample', reason: 'the label is unchanged; only the hold is gone');
    });

    test('replaces build13 Fix 2 hold: Send Day and the pickup on a Waiting-on-project day go now', () async {
      final (store, hub, _, d) = await waiting();
      for (final t in ['21', '22']) {
        (await store.addSample(d)).truck = t;
      }
      d.notes = 'n';
      final r = await store.sendDay(d);
      expect(r.error, isNull);
      expect(r.sent, 2);
      expect(r.notesSent, isTrue);
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'Pickup 1', dayId: d.id);
      final r3 = await store.sendPickup(pk, proj);
      expect(r3.error, isNull);
      expect(r3.sent, 1);
      expect(rows(hub, 'concrete_sample'), hasLength(2));
      expect(rows(hub, 'pickup_request').single['work_order_id'], isNull);
      expect(store.sentPickups, contains('pk1'));
      expect(store.outbox, isEmpty);
    });

    test('an item an older build queued as Waiting on project goes on the next retry', () async {
      final (store, hub, _, d) = await waiting();
      final s = await store.addSample(d);
      s.truck = '21';
      store.outbox.add(OutboxItem(kind: 'sample', id: s.id)..lastError = waitingOnProjectDetail);
      expect(await store.retryOutbox(), 1);
      expect(rows(hub, 'concrete_sample'), hasLength(1));
      expect(store.outbox, isEmpty);
    });

    test('replaces build13 Fix 2: Pick from Master in the Project box links the day and the rows already sent go again, linked', () async {
      final (store, hub, p, d) = await waiting();
      hub.workOrders = [Map<String, dynamic>.of(_a)];
      final s = await store.addSample(d);
      s.truck = '21';
      d.notes = 'n';
      await store.sendSample(s);
      expect(rows(hub, 'concrete_sample').single['work_order_id'], isNull);
      await store.enterProjectNumber(p, d, number: '26-0412', hubProjectId: 'pr-a', workOrderId: 'wo-a', woNumber: 'WO3-26-03715', contractor: 'Ortiz Concrete');
      expect(d.workOrderId, 'wo-a');
      expect(await store.retryOutbox(), 2);
      expect(rows(hub, 'concrete_sample'), hasLength(1), reason: 'same row, no duplicate');
      expect(rows(hub, 'concrete_sample').single['work_order_id'], 'wo-a');
      expect(rows(hub, 'field_day_notes').single['work_order_id'], 'wo-a');
      expect(store.outbox, isEmpty);
    });

    test('replaces build13 Fix 2: project number typed, then the WO comes from Master: the rows go again, linked', () async {
      final (store, hub, p, d) = await waiting();
      hub.workOrders = [Map<String, dynamic>.of(_a)];
      final s = await store.addSample(d);
      s.truck = '21';
      d.notes = 'n';
      await store.sendDay(d);
      await store.enterProjectNumber(p, d, number: '260347.3');
      expect(waitingOnProject(p, d), isFalse);
      await store.fillDayFromMaster(p, d, workOrderId: 'wo-a', woNumber: 'WO3-26-03715', hubProjectId: 'pr-a');
      expect(await store.retryOutbox(), 2);
      expect(rows(hub, 'concrete_sample').single['work_order_id'], 'wo-a');
      expect(store.outbox, isEmpty);
    });
  });

  // ---------------------------------------------------------------- item 2
  group('Item 2: a pickup naming a real WO not in Master is never held', () {
    test('replaces crete16 Fix 1 / r5 S1 hold: not from a day, typed WO not in Master: sent now, quietly queued, links once Master has it', () async {
      final (s, hub) = await gw([]);
      final pk = pm.Pickup(id: 'pk9', projectId: 'pp1', title: 'T', workOrder: 'WO1-26-31678');
      final r = await s.sendPickup(pk, pm.Project(id: 'pp1', name: 'SR 57-60'));
      expect(r.error, isNull);
      expect(r.sent, 1);
      expect(rows(hub, 'pickup_request').single['work_order_id'], isNull);
      expect(s.sentPickups, contains('pk9'));
      expect(s.needsWorkOrder('pickup', 'pk9'), isFalse);
      expect(s.outbox.single.lastError, awaitingWoDetail);
      // Still not in Master: a retry only looks it up, nothing is written again.
      final writes = hub.testWrites;
      s.pickupJobs['pk9'] = (pk, pm.Project(id: 'pp1', name: 'SR 57-60'));
      await s.retryOutbox(now: DateTime.now().add(const Duration(hours: 1)));
      expect(hub.testWrites, writes);
      expect(rows(hub, 'pickup_request'), hasLength(1));
      // It shows up in Master: the next retry links the same row.
      hub.workOrders = [Map<String, dynamic>.of(_wo)];
      await s.retryOutbox(now: DateTime.now().add(const Duration(hours: 2)));
      expect(rows(hub, 'pickup_request'), hasLength(1));
      expect(rows(hub, 'pickup_request').single['work_order_id'], 'wo-31678');
      expect(s.outbox, isEmpty);
    });

    test('replaces r5 S1 hold: from a day linked to a record Master does not have, typed real WO: sent now, unlinked', () async {
      final (s, hub) = await gw([]);
      final p = FieldProject(id: 'p1', name: 'Prado', number: '26-0412');
      s.projects = [p];
      final d = await s.addDay(p, date: DateTime(2026, 12, 10), woNumber: 'WO3-26-00002');
      d.workOrderId = 'wo-x';
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id);
      final r = await s.sendPickup(pk, proj);
      expect(r.error, isNull);
      expect(rows(hub, 'pickup_request').single['work_order_id'], isNull);
      expect(s.needsWorkOrder('pickup', 'pk1'), isFalse);
    });

    Future<(FieldStore, FieldDay, HttpFakeHub, pm.Pickup)> split(List<Map<String, dynamic>> masters, List<String> wos) async {
      final (s, hub) = await gw(masters);
      final p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: '26-0412');
      s.projects = [p];
      final d = await s.addDay(p, date: DateTime(2026, 12, 10));
      final samples = <pm.Sample>[];
      for (var i = 0; i < wos.length; i++) {
        final t = await s.addSample(d);
        t.woNumber = wos[i];
        samples.add(pm.Sample(id: 's$i', testId: t.id, sets: 1, perSet: 1, mixId: 'M$i'));
      }
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', dayId: d.id, samples: samples, photos: [pm.PickupPhoto(id: 'ph1', bytes: [1, 2, 3], name: 'a.jpg')]);
      s.pickupJobs['pk1'] = (pk, proj);
      return (s, d, hub, pk);
    }

    /// Replaces r8 partial(): A on WO A (in Master), B on WO B (not in Master): both parts send now.
    Future<(FieldStore, FieldDay, HttpFakeHub, pm.Pickup)> both() async {
      final (s, d, hub, pk) = await split([_a], ['WO3-26-03715', 'WO3-26-03716']);
      final r = await s.sendPickup(pk, proj);
      expect(r.error, isNull);
      expect(pickupKeys(hub).toSet(), {'pickup-pk1-WO3-26-03715', 'pickup-pk1-WO3-26-03716'});
      return (s, d, hub, pk);
    }

    test('replaces r7 hold: one WO missing from Master: both parts send now (that one unlinked); it links once Master has it; no duplicates', () async {
      final (s, _, hub, pk) = await split([_a], ['WO3-26-03715', 'WO3-26-03716', 'WO3-26-03715']);
      final r = await s.sendPickup(pk, proj);
      expect(r.error, isNull);
      final byWo = {for (final r in rows(hub, 'pickup_request')) (r['details'] as Map)['work_order_number']: r};
      expect(byWo['WO3-26-03715']!['work_order_id'], 'wo-a');
      expect(byWo['WO3-26-03716']!['work_order_id'], isNull);
      expect(s.sentPickups, contains('pk1'));
      expect(s.outbox.single.lastError, awaitingWoDetail);
      await s.retryOutbox(now: DateTime.now().add(const Duration(hours: 1)));
      expect(rows(hub, 'pickup_request'), hasLength(2));
      hub.workOrders = [Map<String, dynamic>.of(_a), Map<String, dynamic>.of(_b)];
      await s.retryOutbox(now: DateTime.now().add(const Duration(hours: 2)));
      final after = {for (final r in rows(hub, 'pickup_request')) (r['details'] as Map)['work_order_number']: r};
      expect(rows(hub, 'pickup_request'), hasLength(2));
      expect(after['WO3-26-03716']!['work_order_id'], 'wo-b');
      expect(s.outbox, isEmpty);
      await s.sendPickup(pk, proj);
      expect(rows(hub, 'pickup_request'), hasLength(2));
    });

    test('replaces r8: both parts sent, then the samples are edited onto one WO: the old part rows go, 1 row left', () async {
      final (s, d, hub, pk) = await both();
      d.samples.last.woNumber = 'WO3-26-03715';
      expect((await s.sendPickup(pk, proj)).error, isNull);
      expect(pickupKeys(hub), ['pickup-pk1']);
      expect(rows(hub, 'pickup_request').single['work_order_id'], 'wo-a');
    });

    test('replaces r8: both parts sent, then both samples move to a third WO: 1 row left', () async {
      final (s, d, hub, pk) = await both();
      hub.workOrders = [Map<String, dynamic>.of(_a), Map<String, dynamic>.of(_c)];
      for (final t in d.samples) {
        t.woNumber = 'WO3-26-03717';
      }
      expect((await s.sendPickup(pk, proj)).error, isNull);
      expect(pickupKeys(hub), ['pickup-pk1']);
      expect(rows(hub, 'pickup_request').single['work_order_id'], 'wo-c');
    });

    test('replaces r8: both parts sent, then the samples move to two other WOs: 2 rows left', () async {
      final (s, d, hub, pk) = await both();
      hub.workOrders = [Map<String, dynamic>.of(_b), Map<String, dynamic>.of(_c)];
      d.samples.first.woNumber = 'WO3-26-03717';
      expect((await s.sendPickup(pk, proj)).error, isNull);
      expect(pickupKeys(hub).toSet(), {'pickup-pk1-WO3-26-03716', 'pickup-pk1-WO3-26-03717'});
    });

    test('replaces r8: both parts sent, then the pickup is deleted: every part row goes', () async {
      final (s, _, hub, _) = await both();
      await s.deletePickupFromHub('pk1');
      expect(rows(hub, 'pickup_request'), isEmpty);
      expect(s.pickupKeys, isEmpty);
    });

    test('replaces r8: both parts sent, B appears in Master, retry: both linked, no duplicates; delete removes both', () async {
      final (s, _, hub, _) = await both();
      hub.workOrders = [Map<String, dynamic>.of(_a), Map<String, dynamic>.of(_b)];
      await s.retryOutbox(now: DateTime.now().add(const Duration(hours: 2)));
      expect(pickupKeys(hub).toSet(), {'pickup-pk1-WO3-26-03715', 'pickup-pk1-WO3-26-03716'});
      expect(rows(hub, 'pickup_request').map((r) => r['work_order_id']).toSet(), {'wo-a', 'wo-b'});
      await s.retryOutbox(now: DateTime.now().add(const Duration(hours: 3)));
      expect(rows(hub, 'pickup_request'), hasLength(2));
      await s.deletePickupFromHub('pk1');
      expect(rows(hub, 'pickup_request'), isEmpty);
    });

    test('replaces r8: whole first, then a split with a WO not in Master: both parts go, a delete removes everything', () async {
      final (s, d, hub, pk) = await split([_a], ['WO3-26-03715', 'WO3-26-03715']);
      expect((await s.sendPickup(pk, proj)).error, isNull);
      expect(pickupKeys(hub), ['pickup-pk1']);
      d.samples.last.woNumber = 'WO3-26-03716';
      expect((await s.sendPickup(pk, proj)).error, isNull);
      expect(pickupKeys(hub).toSet(), {'pickup-pk1-WO3-26-03715', 'pickup-pk1-WO3-26-03716'});
      await s.deletePickupFromHub('pk1');
      expect(rows(hub, 'pickup_request'), isEmpty);
    });
  });

  // ---------------------------------------------------------------- item 3
  group('Item 3: a blank Specimens cast stays blank', () {
    final day = FieldDay(id: 'd11', date: DateTime(2026, 12, 11));
    final p = FieldProject(id: 'p1', name: 'SR 57-60', number: '230383.1');

    test('real Dec 11 Sample 3 (cast never stamped): Date cast, hub, Review and report are blank, never Sampled', () {
      expect(effectiveCastAt(_s3()), isNull);
      expect(effectiveInfo(_s3(), 'date_cast', day: day), '12/12/26'); // +22 (Chris, Dec 23): Date cast from the Sampled date
      final h = sampleHubDetails(project: p, day: day, s: _s3());
      expect(h['times']['cast'], isNull);
      expect((h['test_info'] as Map)['date_cast'], '12/12/26'); // +22
      expect(sampleReviewDetails(project: p, day: day, s: _s3())['times']['Specimens cast'], '');
      expect(h['times']['sampled'], startsWith('2026-12-12T05:31'), reason: 'Sampled itself is unchanged');
    });

    test('real Dec 11 Sample 1 (cast stamped) is unchanged: 12/11 11:35 PM', () {
      expect(effectiveCastAt(_s1()), DateTime(2026, 12, 11, 23, 35));
      expect(effectiveInfo(_s1(), 'date_cast', day: day), '12/11/26');
    });

    test('a pickup made from the day leaves Sample 3 cast blank', () async {
      final pickups = PickupStore(documentsDir: Directory.systemTemp.createTempSync('crete18pk'));
      await pickups.load();
      final d = FieldDay(id: 'd11', date: DateTime(2026, 12, 11));
      final a = _s1(), b = _s3();
      d.samples.addAll([a, b]);
      final pk = await pickupFromDay(pickups, p, d, [a, b]);
      expect(pk.samples[0].castAt, DateTime(2026, 12, 11, 23, 35));
      expect(pk.samples[1].castAt, isNull);
    });
  });

  // ---------------------------------------------------------------- item 4
  group('Item 4: night job: each time shows on the calendar day it happened', () {
    Future<(FieldStore, FieldDay, FieldSample, FieldSample)> night() async {
      final store = testStore(hub: FakeHub()..online = false);
      final p = await store.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await store.addDay(p, date: DateTime(2026, 12, 11));
      final a = _s1(), b = _s3();
      d.samples.addAll([a, b]);
      return (store, d, a, b);
    }

    Future<void> pump(WidgetTester tester, Widget w) async {
      tester.view.physicalSize = const Size(1170, 4000);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(theme: merkTheme(), home: w));
      await tester.pumpAndSettle();
    }

    String tileText(WidgetTester tester, String t) {
      final texts = find.descendant(of: find.byKey(ValueKey('tile-$t')), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data ?? '').toList();
      return texts.last;
    }

    testWidgets('Sample 1 page: Specimens cast tile shows 12/11/26 11:35 PM (saved 12/12), and its Edit time dialog opens on 12/11/26', (tester) async {
      final (store, d, a, _) = await tester.runAsync(night) as (FieldStore, FieldDay, FieldSample, FieldSample);
      await pump(tester, SampleScreen(store: store, day: d, sample: a));
      await tester.scrollUntilVisible(find.byKey(const ValueKey('tile-cast')), 300, scrollable: find.byType(Scrollable).first);
      expect(tileText(tester, 'cast'), '12/11/26 11:35 PM');
      expect(tileText(tester, 'sampled'), '12/11/26 11:26 PM');
      await tester.longPress(find.byKey(const ValueKey('tile-cast')));
      await tester.pumpAndSettle();
      expect((tester.widget(find.byKey(const ValueKey('edit-date'))) as TextField).controller!.text, '12/11/26');
    });

    testWidgets('Sample 3 page: times after midnight stay on 12/12; a blank cast tile stays blank', (tester) async {
      final (store, d, _, b) = await tester.runAsync(night) as (FieldStore, FieldDay, FieldSample, FieldSample);
      await pump(tester, SampleScreen(store: store, day: d, sample: b));
      await tester.scrollUntilVisible(find.byKey(const ValueKey('tile-cast')), 300, scrollable: find.byType(Scrollable).first);
      expect(tileText(tester, 'placed'), '12/12/26 5:24 AM');
      expect(tileText(tester, 'sampled'), '12/12/26 5:31 AM');
      expect(tileText(tester, 'cast'), 'Tap to stamp');
    });

    testWidgets('Test Info: the Date cast Edit time dialog opens on 12/11/26 for Sample 1', (tester) async {
      final (store, d, a, _) = await tester.runAsync(night) as (FieldStore, FieldDay, FieldSample, FieldSample);
      await pump(tester, TestInfoScreen(store: store, day: d, sample: a));
      await tester.scrollUntilVisible(find.byKey(const ValueKey('ti-date_cast')), 300, scrollable: find.byType(Scrollable).first);
      final f = find.descendant(of: find.byKey(const ValueKey('ti-date_cast')), matching: find.byType(TextField));
      await tester.ensureVisible(f.first);
      await tester.pumpAndSettle();
      await tester.tap(f.first);
      await tester.pumpAndSettle();
      expect((tester.widget(find.byKey(const ValueKey('edit-date'))) as TextField).controller!.text, '12/11/26');
    });
  });

  // ---------------------------------------------------------------- item 5
  group('Item 5: a pickup writes each sample\'s own actual cast date and time', () {
    test('the saved Dec 11 pickup (S1 12/12 11:35 PM, S3 Sampled) is sent with S1 12/11 11:35 PM and S3 blank', () async {
      final (s, hub) = await gw([]);
      final p = FieldProject(id: 'p1', name: 'SR 57-60', number: '230383.1');
      s.projects = [p];
      final d = FieldDay(id: 'hp02pc0yav3', date: DateTime(2026, 12, 11));
      final a = _s1(), b = _s3();
      d.samples.addAll([a, b]);
      p.days.add(d);
      final pickups = PickupStore(documentsDir: Directory.systemTemp.createTempSync('crete18pk5'));
      await pickups.load();
      pickupHooks.store = pickups;
      final pk = pm.Pickup(id: '66270355a2625438', projectId: 'pp1', title: 'T', dayId: d.id, date: DateTime(2026, 12, 11), samples: [
        pm.Sample(id: 'l1', testId: a.id, sets: 1, perSet: 4, castAt: DateTime(2026, 12, 12, 23, 35)),
        pm.Sample(id: 'l3', testId: b.id, sets: 1, perSet: 4, castAt: DateTime(2026, 12, 12, 5, 31, 50, 175, 348)),
      ]);
      pickups.pickups.add(pk);
      final r = await s.sendPickup(pk, pm.Project(id: 'pp1', name: 'SR 57-60'));
      expect(r.error, isNull);
      final det = rows(hub, 'pickup_request').single['details'] as Map;
      final lines = det['samples'] as List;
      expect(lines[0]['castAt'], '2026-12-11T23:35:00.000');
      expect(lines[1]['castAt'], isNull);
      expect(det['report_text'], contains('Date & time cast: 12/11/26 11:35 PM'));
      expect(pk.samples[0].castAt, DateTime(2026, 12, 11, 23, 35), reason: 'saved on the phone too');
      expect(det['date'], startsWith('2026-12-11'), reason: 'the pickup date itself is untouched');
    });

    test('real Dec 7 daytime pickup: a line copied from Sampled (11:55 AM) before the cast was stamped is written with the actual cast, 12:00 PM', () {
      final d = FieldDay(id: 'houx6ihsr01', date: DateTime(2026, 12, 7));
      final t = FieldSample(id: 'hov1wrmj0t6', number: 3)
        ..times[TruckTime.sampled] = DateTime(2026, 12, 7, 11, 55, 16, 278, 609)
        ..times[TruckTime.cast] = DateTime(2026, 12, 7, 12, 0);
      d.samples.add(t);
      final pk = pm.Pickup(id: '66211448f7fcf718', projectId: 'pp1', title: 'T', dayId: d.id, samples: [
        pm.Sample(id: '66211448f8fca722-1', testId: t.id, castAt: DateTime(2026, 12, 7, 11, 55, 16, 278, 609)),
      ]);
      expect(refreshPickupCasts(pk, d), isTrue);
      expect(pk.samples.single.castAt, DateTime(2026, 12, 7, 12, 0));
    });

    test('a cast time typed on the pickup and a blank line are left as they are', () {
      final d = FieldDay(id: 'd', date: DateTime(2026, 12, 11));
      final a = _s1(), b = _s3();
      d.samples.addAll([a, b]);
      final pk = pm.Pickup(id: 'x', projectId: 'pp1', title: 'T', dayId: 'd', samples: [
        pm.Sample(id: 'l1', testId: a.id, castAt: DateTime(2026, 12, 11, 23, 50)), // typed on the pickup
        pm.Sample(id: 'l3', testId: b.id),
      ]);
      expect(refreshPickupCasts(pk, d), isFalse);
      expect(pk.samples[0].castAt, DateTime(2026, 12, 11, 23, 50));
      expect(pk.samples[1].castAt, isNull);
    });

    test('opening the day\'s pickup again and app launch (wiring) fix a saved copy', () async {
      final store = testStore(hub: FakeHub()..online = false);
      final p = await store.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await store.addDay(p, date: DateTime(2026, 12, 11));
      final a = _s1(), b = _s3();
      d.samples.addAll([a, b]);
      final pickups = PickupStore(documentsDir: Directory.systemTemp.createTempSync('crete18pk6'));
      await pickups.load();
      final first = await pickupFromDay(pickups, p, d, [a, b]);
      first.samples[0].castAt = DateTime(2026, 12, 12, 23, 35); // as saved before +16
      first.samples[1].castAt = b.times[TruckTime.sampled]; // as saved by +16/+17
      final again = await pickupFromDay(pickups, p, d, [a, b]);
      expect(identical(again, first), isTrue);
      expect(again.samples[0].castAt, DateTime(2026, 12, 11, 23, 35));
      expect(again.samples[1].castAt, isNull);
      first.samples[0].castAt = DateTime(2026, 12, 12, 23, 35);
      wirePickups(store, pickups);
      expect(first.samples[0].castAt, DateTime(2026, 12, 11, 23, 35));
    });
  });

  // ---------------------------------------------------------------- item 6
  group('Item 6: numbering', () {
    Future<(FieldStore, FakeHub, FieldProject, FieldDay, FieldDay)> twoDays() async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'SR 57-60', number: '230383.1');
      final a = await store.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final b = await store.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      return (store, hub, p, a, b);
    }

    Future<FieldSample> add(FieldStore s, FieldDay d) async => (await s.addSample(d))..truck = '1';

    test('two Crete days on the same job and date keep counting: 1, 2 then 3, 4', () async {
      final (store, _, p, a, b) = await twoDays();
      await add(store, a);
      await add(store, a);
      await add(store, b);
      await add(store, b);
      expect(a.samples.map((x) => x.number), [1, 2]);
      expect(b.samples.map((x) => x.number), [3, 4]);
      expect(effectiveInfo(b.samples.first, 'field_sample_id', day: b), '3'); // +22 (Chris, Dec 23): plain sample number
      final other = await store.addDay(p, date: DateTime(2026, 12, 12));
      expect((await add(store, other)).number, 1, reason: 'another date starts again');
      final p2 = await store.addProject(name: 'Prado', number: '26-0412');
      final d2 = await store.addDay(p2, date: DateTime(2026, 12, 11));
      expect((await add(store, d2)).number, 1, reason: 'another job starts again');
    });

    test('delete closes the gap across both days, also days later after everything was sent (1,2,3,4 delete 2 -> 2,3)', () async {
      final (store, hub, _, a, b) = await twoDays();
      final x = [await add(store, a), await add(store, a), await add(store, b), await add(store, b)];
      await store.sendDay(a);
      await store.sendDay(b);
      await store.deleteSample(a, x[1]);
      expect(a.samples.map((s) => s.number), [1]);
      expect(b.samples.map((s) => s.number), [2, 3]);
      await store.retryOutbox();
      final ids = [for (final w in hub.rows.values) if (w.recordType == 'concrete_sample') w.sampleId]..sort();
      expect(ids, ['1', '2', '3']); // +22 (Chris, Dec 23): plain sample number
      expect(store.outbox, isEmpty);
    });

    test('Recently Deleted closes the gap across both days too', () async {
      final (store, _, _, a, b) = await twoDays();
      final x = [await add(store, a), await add(store, a), await add(store, b)];
      await store.moveSampleToRecentlyDeleted(a, x[0]);
      expect(a.samples.map((s) => s.number), [1]);
      expect(b.samples.map((s) => s.number), [2]);
    });

    test('delete the last (3) -> the next new sample is 3, not 4', () async {
      final (store, _, _, a, b) = await twoDays();
      await add(store, a);
      await add(store, a);
      final last = await add(store, b);
      await store.deleteSample(b, last);
      expect((await add(store, b)).number, 3);
    });

    test('next new number = highest existing number + 1 (an old gap 1, 3 gives 4)', () async {
      final store = testStore(hub: FakeHub());
      final p = await store.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await store.addDay(p, date: DateTime(2026, 12, 11));
      d.samples.addAll([_s1(), _s3()]);
      expect((await add(store, d)).number, 4);
    });

    test('a typed (manual) Field sample ID is never changed by a renumber', () async {
      final (store, _, _, a, b) = await twoDays();
      final x = [await add(store, a), await add(store, a), await add(store, b)];
      x[2].info['field_sample_id'] = 'WO1-26-31678-C07';
      await store.deleteSample(a, x[0]);
      // 1.0.0+18 r2 (BeeBoop, C): a typed-ID sample keeps its number exactly.
      expect(x[2].number, 3);
      expect(effectiveInfo(x[2], 'field_sample_id', day: b), 'WO1-26-31678-C07');
      expect(sendFieldSampleId(b, x[2]), 'WO1-26-31678-C07');
    });
  });

  // ---------------------------------------------------------------- item 7
  group('Item 7: the WO pattern is unchanged; a rejected WO never holds the send', () {
    test('a WO must end in 5 digits', () {
      for (final ok in ['WO1-26-31678', 'W01-26-31678', 'wo3-26-03715']) {
        expect(isValidWo(ok), isTrue, reason: ok);
      }
      for (final bad in ['W01-26-0418', 'WO1-26-1234', 'WO1-26-123456', '121126-163', 'WO1-26-3167A', '']) {
        expect(isValidWo(bad), isFalse, reason: bad);
      }
    });

    test('a rejected WO on the day: the sample and the pickup still go now', () async {
      final (s, hub) = await gw([]);
      final p = FieldProject(id: 'p1', name: 'SR 57-60', number: '230383.1');
      s.projects = [p];
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'W01-26-0418');
      final x = await s.addSample(d);
      x.truck = '1963';
      expect((await s.sendSample(x)).sent, 1);
      final r = await s.sendPickup(pm.Pickup(id: 'pk', projectId: 'pp1', title: 'T', workOrder: 'W01-26-0418', dayId: d.id), proj);
      expect(r.error, isNull);
      expect(rows(hub, 'pickup_request'), hasLength(1));
      final r2 = await s.sendPickup(pm.Pickup(id: 'pk2', projectId: 'pp1', title: 'T', workOrder: 'W01-26-0418'), proj);
      expect(r2.error, isNull);
      expect(rows(hub, 'pickup_request'), hasLength(2));
      // The samples get the pickup line (an update of the same rows), then nothing waits.
      await s.retryOutbox();
      expect(s.outbox, isEmpty, reason: 'nothing waits on a rejected WO');
    });
  });
  // ================================================================ r2
  // 1.0.0+18 r2 (Dec 16): A, C, D, restore, and item 1 files (hub unfiled
  // folder, migration 17, RELINK_DESIGN 3.1-3.3). Fake hub only.
  group('r2 Item 1 files: hub unfiled folder', () {
    const uid = HttpFakeHub.userId;
    Future<(SupabaseHubGateway, HttpFakeHub)> gateway() async {
      final hub = HttpFakeHub()..workOrders = [];
      final c = hub.newClient();
      await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
      return (SupabaseHubGateway(client: c), hub);
    }

    HubFile f(List<int> b) => HubFile(name: 'x.jpg', bytes: Uint8List.fromList(b), mime: 'image/jpeg', note: 'n');
    const none = HubTarget(companyId: 'co-1', userId: uid);
    const linked = HubTarget(companyId: 'co-1', userId: uid, projectId: 'pr-57', workOrderId: 'wo-31678');
    const name = 'crete-pro-2026-12-11-hp02pfoa1o4-truck_ticket.jpg';
    const unfiled = 'co-1/unfiled/$uid/$name';
    const filed = 'co-1/pr-57/$name';

    test('no project: the file goes to {company}/unfiled/{uid}/{name}; row with no project and no work order', () async {
      final (g, hub) = await gateway();
      expect(await g.uploadFile(const HubTarget(companyId: 'co-1', userId: uid, workOrderId: 'wo-x'), name, f([1])), unfiled);
      expect(hub.storage, {unfiled});
      final row = hub.uploads[unfiled]!;
      expect(row['project_id'], isNull);
      expect(row['work_order_id'], isNull, reason: 'a work_order_id would let the hub fill the project: never sent for an unfiled file');
      expect(row['uploaded_by'], uid);
    });

    test('relink: Storage move first, then the same row updated by storage_path; no new row; a retry changes nothing', () async {
      final (g, hub) = await gateway();
      await g.uploadFile(none, name, f([1]));
      hub.log.clear();
      expect(await g.relinkFile(linked, unfiled), filed);
      final i = hub.log.indexWhere((l) => l == 'POST /storage/v1/object/move');
      final j = hub.log.indexWhere((l) => l == 'PATCH /rest/v1/uploads');
      expect(i, greaterThanOrEqualTo(0));
      expect(j, greaterThan(i), reason: 'move first, then the row');
      expect(hub.log.where((l) => l == 'POST /rest/v1/uploads'), isEmpty, reason: 'never a new row');
      expect(hub.storage, {filed});
      expect(hub.uploads.keys, [filed]);
      expect(hub.uploads[filed]!['project_id'], 'pr-57');
      expect(hub.uploads[filed]!['work_order_id'], 'wo-31678');
      expect(hub.moves, ['$unfiled -> $filed']);
      // Retry: nothing changes.
      expect(await g.relinkFile(linked, unfiled), filed);
      expect(hub.moves, hasLength(1));
      expect(hub.uploads.keys, [filed]);
      expect(hub.storage, {filed});
    });

    test('stopped between the move and the row update: the retry sees the file moved and finishes the row', () async {
      final (g, hub) = await gateway();
      await g.uploadFile(none, name, f([1]));
      hub.failRowUpdateOnce = true;
      await expectLater(g.relinkFile(linked, unfiled), throwsA(anything));
      expect(hub.storage, {filed});
      expect(hub.uploads.keys, [unfiled], reason: 'the row still says unfiled');
      expect(await g.relinkFile(linked, unfiled), filed);
      expect(hub.uploads.keys, [filed]);
      expect(hub.uploads[filed]!['project_id'], 'pr-57');
    });

    test('a different file already at the project path: moved to unfiled-{uid}/ inside the project folder; neither file overwritten', () async {
      final (g, hub) = await gateway();
      await g.uploadFile(none, name, f([1]));
      await g.uploadFile(linked, name, f([9]));
      final other = Map<String, dynamic>.of(hub.uploads[filed]!);
      const alt = 'co-1/pr-57/unfiled-$uid/$name';
      hub.log.clear(); // 1.0.0+18 r3 (BeeBoop grade): no-insert check
      expect(await g.relinkFile(linked, unfiled), alt);
      expect(hub.log.where((l) => l == 'POST /rest/v1/uploads'), isEmpty, reason: 'never a new row (1.0.0+18 r3)');
      expect(hub.storage, {filed, alt});
      expect(hub.uploads[filed], other, reason: 'the other file and its row are untouched');
      expect(hub.uploads[alt]!['project_id'], 'pr-57');
      expect(hub.uploads.containsKey(unfiled), isFalse);
    });

    test('the file is on neither path: relink says so (null) and the store sends it again to the project path', () async {
      final (g, hub) = await gateway();
      expect(await g.relinkFile(linked, unfiled), isNull);
      expect(hub.moves, isEmpty);
    });

    test('the WO is already on the hub at send time: the normal project path, never unfiled', () async {
      final (s, hub) = await gw([_wo]);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final x = await s.addSample(d);
      x.truck = '1963';
      File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      expect((await s.sendSample(x)).error, isNull);
      expect(hub.uploads.keys.single, startsWith('co-1/pr-57/'));
      expect(hub.moves, isEmpty);
    });

    test('store: a sample picture with no Master record goes now to unfiled; the link moves it (same row, no second upload); nothing left on the phone', () async {
      final (s, hub) = await gw([]);
      final p = await s.addProject(name: 'SR 57-60');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11));
      final x = await s.addSample(d);
      x.truck = '1963';
      File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      expect((await s.sendSample(x)).error, isNull);
      final first = hub.uploads.keys.single;
      expect(first, startsWith('co-1/unfiled/$uid/'));
      expect(x.photos.single.hubPath, first);
      expect(s.outbox.where((o) => o.id == x.id && o.lastError != awaitingWoDetail), isEmpty, reason: 'nothing waits on the phone for a missing WO or project');
      final ticket = rows(hub, 'concrete_sample').single['details']['photos'];
      expect(ticket.toString(), contains(first));
      hub.workOrders = [Map<String, dynamic>.of(_wo)];
      await s.fillDayFromMaster(p, d, workOrderId: 'wo-31678', woNumber: 'WO1-26-31678');
      hub.log.clear();
      await s.retryOutbox(now: DateTime.now().add(const Duration(minutes: 2)));
      final moved = first.replaceFirst('co-1/unfiled/$uid/', 'co-1/pr-57/');
      expect(hub.moves, ['$first -> $moved']);
      expect(hub.uploads.keys, [moved]);
      expect(hub.uploads[moved]!['project_id'], 'pr-57');
      expect(hub.log.where((l) => l.startsWith('POST /storage/v1/object/uploads/')), isEmpty, reason: 'same picture: moved, not uploaded again');
      expect(x.photos.single.hubPath, moved);
      expect(rows(hub, 'concrete_sample').single['details']['photos'].toString(), contains(moved));
      expect(rows(hub, 'concrete_sample').single['details']['photos'].toString(), isNot(contains('/unfiled/')));
    });

    test('store: pickup photo and route picture go to unfiled with no project; the list survives a restart; the link moves them', () async {
      final (s, hub) = await gw([]);
      final p = await s.addProject(name: 'SR 57-60');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11));
      pickupHooks.routeImage = (_) async => Uint8List.fromList([7, 7]);
      addTearDown(() => pickupHooks.routeImage = null);
      final pk = pm.Pickup(id: 'pkf', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id, photos: [pm.PickupPhoto(id: 'q1', bytes: [1, 2])]);
      expect((await s.sendPickup(pk, proj)).error, isNull);
      expect(hub.uploads.keys.where((k) => k.startsWith('co-1/unfiled/$uid/crete-pro-pickup-pkf')), hasLength(2));
      expect(s.unfiledFiles, hasLength(2));
      final details = rows(hub, 'pickup_request').single['details'] as Map;
      expect(details['route_image'], startsWith('co-1/unfiled/'));
      // Restart: the list comes back.
      final s2 = FieldStore(hub: s.hub, documentsDir: s.documentsDir, remote: RemoteService(), voice: VoiceEngine());
      await s2.load();
      expect(s2.unfiledFiles, s.unfiledFiles);
      // Link: the send that follows moves both, same rows.
      hub.workOrders = [Map<String, dynamic>.of(_wo)];
      await s.fillDayFromMaster(p, d, workOrderId: 'wo-31678', woNumber: 'WO1-26-31678');
      s.pickupJobs['pkf'] = (pk, proj);
      await s.retryOutbox(now: DateTime.now().add(const Duration(minutes: 2)));
      expect(hub.moves, hasLength(2));
      expect(hub.uploads.keys.where((k) => k.contains('/unfiled/')), isEmpty);
      expect(hub.uploads.keys.where((k) => k.startsWith('co-1/pr-57/crete-pro-pickup-pkf')), hasLength(2));
      expect(s.unfiledFiles, isEmpty);
      expect((rows(hub, 'pickup_request').single['details'] as Map)['route_image'], startsWith('co-1/pr-57/'));
    });

    test('store: a picture whose hub copy went missing is sent again to the project path', () async {
      final (s, hub) = await gw([_wo]);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final x = await s.addSample(d);
      x.truck = '1963';
      File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg')..hubPath = unfiled);
      expect((await s.sendSample(x)).error, isNull);
      expect(hub.uploads.keys.single, startsWith('co-1/pr-57/'));
      expect(x.photos.single.hubPath, startsWith('co-1/pr-57/'));
    });
  });

  group('r2 C: a typed Field sample ID', () {
    Future<(FieldStore, FieldDay, FieldDay)> twoDays() async {
      final store = testStore(hub: FakeHub());
      final p = await store.addProject(name: 'SR 57-60', number: '230383.1');
      final a = await store.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final b = await store.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      return (store, a, b);
    }

    Future<FieldSample> add(FieldStore s, FieldDay d) async => (await s.addSample(d))..truck = '1';

    test('a typed ID ending in -C07 counts as 7: the next new sample is 8', () async {
      final (store, a, b) = await twoDays();
      final x = [await add(store, a), await add(store, b)];
      setInfo(x[1], 'field_sample_id', 'WO1-26-31678-C07');
      expect((await add(store, a)).number, 8);
    });

    test('a typed ID with no trailing -C digits counts as no number', () async {
      final (store, a, b) = await twoDays();
      final x = [await add(store, a), await add(store, b)];
      setInfo(x[1], 'field_sample_id', 'SR57-NIGHT-C');
      setInfo(x[0], 'field_sample_id', 'C99-WO1-26-31678');
      expect((await add(store, a)).number, 3);
    });

    test('a typed-ID sample keeps its number exactly when the others close up, and is never renumbered', () async {
      final (store, a, b) = await twoDays();
      final x = [await add(store, a), await add(store, a), await add(store, b), await add(store, b)];
      setInfo(x[2], 'field_sample_id', 'WO1-26-31678-C03');
      await store.deleteSample(a, x[0]);
      expect(x[2].number, 3, reason: 'typed: kept');
      expect(x[1].number, 1);
      expect(x[3].number, 2);
      expect(effectiveInfo(x[2], 'field_sample_id', day: b), 'WO1-26-31678-C03');
      expect((await add(store, a)).number, 4);
    });
  });

  group('r2 D: a WO conflict never holds the send', () {
    test('a day linked to a record with a different real WO: sent to the linked record, nothing written, no warning', () async {
      final (s, hub) = await gw([
        {'id': 'wo-3715', 'project_id': 'pr-prado', 'wo_number': 'WO3-26-03715'},
      ]);
      final p = await s.addProject(name: 'Prado', number: '260347.3');
      final d = await s.addDay(p, date: DateTime(2026, 12, 7), woNumber: 'WO3-26-03720', workOrderId: 'wo-3715');
      final x = await s.addSample(d);
      x.truck = '31';
      final r = await s.sendSample(x);
      expect(r.error, isNull);
      expect(r.sent, 1);
      expect(rows(hub, 'concrete_sample').single['work_order_id'], 'wo-3715');
      expect(hub.woWrites, isEmpty);
      expect(d.woNumber, 'WO3-26-03720');
      expect(s.outbox, isEmpty);
    });

    test('a typed WO already on another job record: sent to the linked record, the WO is not written onto it, no message', () async {
      final (s, hub) = await gw([
        {'id': 'wo-d', 'project_id': 'pr-prado', 'wo_number': 'D-77', 'work_date': '2026-12-10'},
        {'id': 'wo-x', 'project_id': 'pr-x', 'wo_number': 'WO3-26-09999', 'work_date': '2026-12-10'},
      ]);
      final p = await s.addProject(name: 'Prado', number: '260347.3');
      final d = await s.addDay(p, date: DateTime(2026, 12, 10), woNumber: 'WO3-26-09999', workOrderId: 'wo-d');
      final x = await s.addSample(d);
      x.truck = '31';
      final r = await s.sendDay(d);
      expect(r.error, isNull);
      expect(rows(hub, 'concrete_sample').single['work_order_id'], 'wo-d');
      expect(hub.woWrites, isEmpty);
      expect(s.outbox, isEmpty);
    });
  });

  group('r2 Restore a whole day: never a repeated number', () {
    Future<(FieldStore, FieldProject, FieldDay, FieldDay)> twoDays() async {
      final store = testStore(hub: FakeHub());
      final p = await store.addProject(name: 'SR 57-60', number: '230383.1');
      final a = await store.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final b = await store.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      return (store, p, a, b);
    }

    Future<FieldSample> add(FieldStore s, FieldDay d) async => (await s.addSample(d))..truck = '1';

    test('numbers reused while the day was deleted: the restored samples go after the highest (5, 6), sent again', () async {
      final (store, p, a, b) = await twoDays();
      await add(store, a);
      await add(store, a);
      final y = [await add(store, b), await add(store, b)];
      expect([for (final s in y) s.number], [3, 4]);
      await store.sendDay(b);
      await store.moveDayToRecentlyDeleted(p, b);
      expect((await add(store, a)).number, 3);
      expect((await add(store, a)).number, 4);
      await store.restoreDay(p, b);
      expect([for (final s in b.samples) s.number], [5, 6]);
      final all = [for (final d in store.numberGroup(a)) for (final s in d.samples) s.number];
      expect(all.toSet().length, all.length, reason: 'no number twice');
      expect(store.outbox.where((o) => o.kind == 'sample' && y.any((s) => s.id == o.id)), hasLength(2), reason: 'sent again with the new numbers');
      expect((await add(store, a)).number, 7);
    });

    test('already above the highest: nothing moves', () async {
      final (store, p, a, b) = await twoDays();
      await add(store, a);
      final y = await add(store, b);
      await store.moveDayToRecentlyDeleted(p, b);
      y.number = 5; // already above the highest (1)
      await store.restoreDay(p, b);
      expect(y.number, 5);
    });

    test('a typed-ID sample on the restored day keeps its number and its ID', () async {
      final (store, p, a, b) = await twoDays();
      await add(store, a);
      final y = [await add(store, b), await add(store, b)];
      setInfo(y[0], 'field_sample_id', 'MY-OWN-ID');
      await store.moveDayToRecentlyDeleted(p, b);
      await add(store, a);
      await add(store, a);
      await store.restoreDay(p, b);
      expect(y[0].number, 2);
      expect(effectiveInfo(y[0], 'field_sample_id', day: b), 'MY-OWN-ID');
      expect(y[1].number, 4, reason: 'after the highest (3)');
    });
  });
  // ================================================================ r3
  // 1.0.0+18 r3 (BeeBoop grade of r2, Dec 16): F1-F5 and the two extra
  // tests. Fake hub only.
  group('r3 relink logs, no insert, alt path first, refused files never hold, restore typed', () {
    const uid = HttpFakeHub.userId;
    Future<(SupabaseHubGateway, HttpFakeHub)> gateway() async {
      final hub = HttpFakeHub()..workOrders = [];
      final c = hub.newClient();
      await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
      return (SupabaseHubGateway(client: c), hub);
    }

    HubFile f(List<int> b) => HubFile(name: 'x.jpg', bytes: Uint8List.fromList(b), mime: 'image/jpeg', note: 'n');
    const none = HubTarget(companyId: 'co-1', userId: uid);
    const linked = HubTarget(companyId: 'co-1', userId: uid, projectId: 'pr-57', workOrderId: 'wo-31678');
    const name = 'crete-pro-2026-12-11-hp02pfoa1o4-truck_ticket.jpg';
    const unfiled = 'co-1/unfiled/$uid/$name';
    const filed = 'co-1/pr-57/$name';
    const alt = 'co-1/pr-57/unfiled-$uid/$name';

    Future<List<String>> logsOf(Future<void> Function() body) async {
      final logs = <String>[];
      final old = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) => logs.add(m ?? '');
      try {
        await body();
      } finally {
        debugPrint = old;
      }
      return logs;
    }

    // A sample with one ticket picture sent with no Master record (unfiled).
    Future<(FieldStore, HttpFakeHub, FieldProject, FieldDay, FieldSample, String)> unfiledSample() async {
      final (s, hub) = await gw([]);
      final p = await s.addProject(name: 'SR 57-60');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11));
      final x = await s.addSample(d);
      x.truck = '1963';
      File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      expect((await s.sendSample(x)).error, isNull);
      final first = hub.uploads.keys.single;
      expect(first, startsWith('co-1/unfiled/$uid/'));
      hub.workOrders = [Map<String, dynamic>.of(_wo)];
      await s.fillDayFromMaster(p, d, workOrderId: 'wo-31678', woNumber: 'WO1-26-31678');
      return (s, hub, p, d, x, first);
    }

    test('F1: the 409 alternate path is logged, naming the old and the alt path', () async {
      final (g, hub) = await gateway();
      await g.uploadFile(none, name, f([1]));
      await g.uploadFile(linked, name, f([9]));
      String? got;
      final logs = await logsOf(() async => got = await g.relinkFile(linked, unfiled));
      expect(got, alt);
      expect(logs.where((l) => l.contains('(409)') && l.contains(unfiled) && l.contains(alt)), hasLength(1));
    });

    test('F1: the 404 fallback is logged with the path it found (and when on neither path)', () async {
      final (g, hub) = await gateway();
      await g.uploadFile(none, name, f([1]));
      await g.relinkFile(linked, unfiled);
      final logs = await logsOf(() async => expect(await g.relinkFile(linked, unfiled), filed));
      expect(logs.where((l) => l.contains('(404)') && l.contains(unfiled) && l.contains('already at $filed')), hasLength(1));
      final (g2, _) = await gateway();
      final logs2 = await logsOf(() async => expect(await g2.relinkFile(linked, unfiled), isNull));
      expect(logs2.where((l) => l.contains('(404)') && l.contains('on neither path')), hasLength(1));
    });

    test('F2: the row update matched nothing and no row is at the new path: logged, refused, no row inserted', () async {
      final (g, hub) = await gateway();
      await g.uploadFile(none, name, f([1]));
      hub.uploads.remove(unfiled); // not this inspector's row (or gone)
      hub.log.clear();
      Object? err;
      final logs = await logsOf(() async {
        try {
          await g.relinkFile(linked, unfiled);
        } catch (e) {
          err = e;
        }
      });
      expect(err, isA<SendError>().having((e) => e.reason, 'reason', SendFail.refused));
      expect(logs.where((l) => l.contains('no uploads row at $filed')), hasLength(1));
      expect(hub.uploads, isEmpty, reason: 'never a row inserted');
      expect(hub.log.where((l) => l == 'POST /rest/v1/uploads'), isEmpty);
    });

    test('F2: store, 409 alt path, row gone and the picture changed: no row inserted at the alt path; rows still go; phone copy and unfiled record kept', () async {
      final (s, hub, _, _, x, first) = await unfiledSample();
      hub.uploads.remove(first);
      final fname = first.split('/').last;
      hub.uploads.clear();
      // The other file at the project path, put there through the same fake hub.
      hub.storage.add('co-1/pr-57/$fname');
      hub.uploads['co-1/pr-57/$fname'] = {'storage_path': 'co-1/pr-57/$fname', 'project_id': 'pr-57', 'note': 'other'};
      File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([4, 5, 6]);
      hub.log.clear();
      final logs = await logsOf(() => s.retryOutbox(now: DateTime.now().add(const Duration(minutes: 2))));
      expect(hub.uploads.keys, ['co-1/pr-57/$fname'], reason: 'no row at the alt path');
      expect(hub.log.where((l) => l == 'POST /rest/v1/uploads'), isEmpty);
      expect(hub.log.where((l) => l.startsWith('POST /storage/v1/object/uploads/')), isEmpty, reason: 'no re-upload after a relink with no row');
      expect(logs.where((l) => l.startsWith('Crete Pro relink') && l.contains('no uploads row at co-1/pr-57/unfiled-$uid/$fname')), hasLength(1));
      expect(logs.where((l) => l.startsWith('Crete Pro file not filed') && l.contains('t.jpg')), hasLength(1));
      expect(x.photos.single.hubPath, first, reason: 'the unfiled record is kept');
      expect(File('${s.documentsDir!.path}/t.jpg').existsSync(), isTrue);
      expect(rows(hub, 'concrete_sample').single['work_order_id'], 'wo-31678', reason: 'the rows still go');
      // r5 TEST EDIT E1 (one rule for refused files): held, quietly pending (no badge); was: isEmpty.
      expect(s.outbox.where((o) => o.id == x.id).map((o) => o.lastError), [FieldStore.heldFileDetail]);
      expect(s.needsAttention('sample', x.id), isFalse);
    });

    test('F3 (BeeBoop BB-A): 409 alt move done, row update dropped, retry: the row goes to the alt file (ours), the other file is untouched', () async {
      final (g, hub) = await gateway();
      await g.uploadFile(none, name, f([1]));
      await g.uploadFile(linked, name, f([9]));
      final other = Map<String, dynamic>.of(hub.uploads[filed]!);
      hub.failRowUpdateOnce = true;
      await expectLater(g.relinkFile(linked, unfiled), throwsA(anything));
      expect(hub.storage, containsAll([filed, alt]));
      final got = await g.relinkFile(linked, unfiled);
      expect(got, alt, reason: 'our file is at the alt path');
      expect(hub.uploads[filed], other, reason: 'the other file and its row are untouched');
      expect(hub.uploads[alt]!['project_id'], 'pr-57');
      expect(hub.uploads.containsKey(unfiled), isFalse);
    });

    test('F4 (BeeBoop BB-B): a picture the hub refuses never holds the sample; logged once, written again on the next send (r5); phone copy kept', () async {
      SharedPreferences.setMockInitialValues({});
      final hub = _RefusingFileHub();
      final s = testStore(hub: hub);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11));
      d.woNumber = 'WO1-26-31678';
      final x = await s.addSample(d);
      x.truck = '1963';
      File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      late SendOutcome r;
      final logs = await logsOf(() async => r = await s.sendSample(x));
      expect(r.error, isNull);
      expect(hub.rows.keys.where((k) => k.startsWith('concrete_sample|')), isNotEmpty, reason: 'the row goes even when a file cannot be filed');
      expect(hub.rows.keys.where((k) => k.startsWith('concrete_sample_review|')), isNotEmpty, reason: 'and the Review row');
      // r5 TEST EDIT E2: held and quietly pending (no badge); was: outbox isEmpty 'no retry loop'.
      expect(s.outbox.map((o) => o.lastError), [FieldStore.heldFileDetail]);
      expect(s.needsAttention('sample', x.id), isFalse);
      expect(logs.where((l) => l.startsWith('Crete Pro file not filed') && l.contains('t.jpg')), hasLength(1));
      expect(File('${s.documentsDir!.path}/t.jpg').existsSync(), isTrue);
      x.truck = '1964';
      final logs2 = await logsOf(() async => r = await s.sendSample(x));
      expect(r.error, isNull);
      expect(hub.tries, 2, reason: 'r5 TEST EDIT E2: the held picture is written again (was: 1, not tried again)');
      expect(logs2.where((l) => l.contains('not filed')), isEmpty, reason: 'logged once');
    });

    test('F4 boundary: no signal on a picture still stops the send so it is retried, as before', () async {
      SharedPreferences.setMockInitialValues({});
      final hub = _OfflineFileHub();
      final s = testStore(hub: hub);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11));
      d.woNumber = 'WO1-26-31678';
      final x = await s.addSample(d);
      x.truck = '1963';
      File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      final r = await s.sendSample(x);
      expect(r.error?.reason, SendFail.offline);
      expect(s.outbox.where((o) => o.id == x.id), hasLength(1), reason: 'queued for the retry');
      expect(s.refusedFiles, isEmpty, reason: 'no signal is not a refusal');
    });

    test('F4: pickup, one refused file is logged and the pickup\'s other files still go', () async {
      final (s, hub) = await gw([]);
      final p = await s.addProject(name: 'SR 57-60');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11));
      pickupHooks.routeImage = (_) async => Uint8List.fromList([7, 7]);
      addTearDown(() => pickupHooks.routeImage = null);
      hub.refuseUpload.add('-photo-1');
      final pk = pm.Pickup(id: 'pkr', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id, photos: [pm.PickupPhoto(id: 'q1', bytes: [1, 2])]);
      late SendOutcome r;
      final logs = await logsOf(() async => r = await s.sendPickup(pk, proj));
      expect(r.error, isNull);
      expect(logs.where((l) => l.contains('not filed') && l.contains('crete-pro-pickup-pkr-photo-1.jpg')), hasLength(1));
      final details = rows(hub, 'pickup_request').single['details'] as Map;
      expect(details['route_image'], startsWith('co-1/unfiled/'), reason: 'the other file still went');
      expect((details['photos'] as List).single['hub_path'], isNull);
      expect(hub.storage.where((k) => k.contains('-route.png')), hasLength(1));
      hub.log.clear();
      final logs2 = await logsOf(() async => r = await s.sendPickup(pk, proj));
      expect(hub.log.where((l) => l.contains('-photo-1')), isNotEmpty, reason: 'r5 TEST EDIT E3: written again (was: isEmpty, not tried again)');
      expect(logs2.where((l) => l.contains('not filed')), isEmpty);
    });

    test('F4: the refused list survives a restart', () async {
      SharedPreferences.setMockInitialValues({});
      final hub = _RefusingFileHub();
      final s = testStore(hub: hub);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11));
      d.woNumber = 'WO1-26-31678';
      final x = await s.addSample(d);
      x.truck = '1963';
      File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      await s.sendSample(x);
      final s2 = FieldStore(hub: hub, documentsDir: s.documentsDir, remote: RemoteService(), voice: VoiceEngine());
      await s2.load();
      expect(s2.refusedFiles, s.refusedFiles);
      expect(s2.refusedFiles, hasLength(1));
    });

    test('F5: a restored day counts a typed -C07 on the job\'s other day: the restored samples start at 8', () async {
      final store = testStore(hub: FakeHub());
      final p = await store.addProject(name: 'SR 57-60', number: '230383.1');
      final a = await store.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final b = await store.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      Future<FieldSample> add(FieldDay d) async => (await store.addSample(d))..truck = '1';
      final x = [await add(a), await add(a)];
      final y = [await add(b), await add(b)];
      expect([for (final s in y) s.number], [3, 4]);
      await store.moveDayToRecentlyDeleted(p, b);
      await add(a);
      setInfo(x[1], 'field_sample_id', 'WO1-26-31678-C07');
      await store.restoreDay(p, b);
      expect([for (final s in b.samples) s.number], [8, 9]);
    });

    test('extra: the phone picture survives a failed relink (unfiled record kept) and a 409 relink', () async {
      final (s, hub, _, _, x, first) = await unfiledSample();
      final phone = File('${s.documentsDir!.path}/t.jpg');
      hub.failRowUpdateOnce = true;
      await s.retryOutbox(now: DateTime.now().add(const Duration(minutes: 2)));
      expect(phone.existsSync(), isTrue);
      expect(x.photos.single.hubPath, first, reason: 'failed relink: the old hub path is kept');
      final (s2, hub2, _, _, x2, first2) = await unfiledSample();
      final fname = first2.split('/').last;
      hub2.storage.add('co-1/pr-57/$fname');
      hub2.uploads['co-1/pr-57/$fname'] = {'storage_path': 'co-1/pr-57/$fname', 'project_id': 'pr-57', 'note': 'other'};
      await s2.retryOutbox(now: DateTime.now().add(const Duration(minutes: 2)));
      expect(File('${s2.documentsDir!.path}/t.jpg').existsSync(), isTrue);
      expect(x2.photos.single.hubPath, 'co-1/pr-57/unfiled-$uid/$fname');
      expect(hub2.uploads.keys.toSet(), {'co-1/pr-57/$fname', 'co-1/pr-57/unfiled-$uid/$fname'});
    });
  });
  // ================================================================ r4
  // 1.0.0+18 r4 (BeeBoop grade of r3, Dec 16): F6 expired-login InvalidJWT
  // wordings, F7 offline / signed-out / retaken-picture boundaries.
  group('r4 F6 expired login from Storage is signed-out; F7 offline, signed-out and retaken picture boundaries', () {
    const uid = HttpFakeHub.userId;
    const expClaim = '"exp" claim timestamp check failed';
    Future<List<String>> logsOf(Future<void> Function() body) async {
      final logs = <String>[];
      final old = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) => logs.add(m ?? '');
      try {
        await body();
      } finally {
        debugPrint = old;
      }
      return logs;
    }

    Future<(FieldStore, HttpFakeHub, FieldSample, String)> unfiledSample4() async {
      final (s, hub) = await gw([]);
      final p = await s.addProject(name: 'SR 57-60');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11));
      final x = await s.addSample(d);
      x.truck = '1963';
      File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      expect((await s.sendSample(x)).error, isNull);
      final first = hub.uploads.keys.single;
      hub.workOrders = [Map<String, dynamic>.of(_wo)];
      await s.fillDayFromMaster(p, d, workOrderId: 'wo-31678', woNumber: 'WO1-26-31678');
      return (s, hub, x, first);
    }

    Future<(FieldStore, FieldSample)> sampleWithPicture(FakeHub hub) async {
      SharedPreferences.setMockInitialValues({});
      final s = testStore(hub: hub);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11));
      d.woNumber = 'WO1-26-31678';
      final x = await s.addSample(d);
      x.truck = '1963';
      File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      return (s, x);
    }

    test('F6: the expired-login wordings ("exp" claim, Invalid Compact JWS) are signed-out; a 42501 uploads-row refusal stays refused', () {
      expect(classifyError(const StorageException(expClaim, statusCode: '400', error: 'InvalidJWT')).reason, SendFail.signIn);
      expect(classifyError(const StorageException('Invalid Compact JWS', statusCode: '400', error: 'InvalidJWT')).reason, SendFail.signIn);
      expect(classifyError(const StorageException('jwt expired', statusCode: '400', error: 'InvalidJWT')).reason, SendFail.signIn);
      expect(classifyError(const PostgrestException(message: 'new row violates row-level security policy for table "uploads"', code: '42501')).reason, SendFail.refused);
      expect(classifyError(const StorageException('new row violates row-level security policy', statusCode: '403', error: 'Unauthorized')).reason, SendFail.refused);
    });

    test('F6 (a): a picture upload answered with the expired-login 400 InvalidJWT: queued (signIn), never refused', () async {
      final (s, hub) = await gw([]);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final x = await s.addSample(d);
      x.truck = '1963';
      File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      hub.storageJwt = expClaim;
      late SendOutcome r;
      final logs = await logsOf(() async => r = await s.sendSample(x));
      expect(r.error?.reason, SendFail.signIn);
      expect(s.outbox.where((o) => o.id == x.id), hasLength(1), reason: 'queued for the retry after sign-in');
      expect(s.refusedFiles, isEmpty);
      expect(logs.where((l) => l.startsWith('Crete Pro file not filed')), isEmpty);
      // Signed in again: the picture goes.
      hub.storageJwt = null;
      await s.retryOutbox(now: DateTime.now().add(const Duration(minutes: 5)));
      expect(hub.storage, isNotEmpty);
      expect(x.photos.single.hubPath, isNotEmpty);
    });

    test('F6 (b): a relink move answered with the expired-login 400 InvalidJWT: queued (signIn), never refused; moved after sign-in', () async {
      final (s, hub, x, first) = await unfiledSample4();
      hub.storageJwt = 'Invalid Compact JWS';
      await s.retryOutbox(now: DateTime.now().add(const Duration(minutes: 2)));
      expect(s.outbox.where((o) => o.id == x.id && o.lastError == SendFail.signIn.name), hasLength(1), reason: 'queued as signed-out');
      expect(s.refusedFiles, isEmpty);
      expect(x.photos.single.hubPath, first, reason: 'the unfiled record is kept');
      hub.storageJwt = null;
      await s.retryOutbox(now: DateTime.now().add(const Duration(minutes: 10)));
      expect(x.photos.single.hubPath, first.replaceFirst('co-1/unfiled/$uid/', 'co-1/pr-57/'));
      expect(hub.uploads[x.photos.single.hubPath]!['project_id'], 'pr-57');
    });

    test('F6 (c): a pickup file answered with the expired-login 400 InvalidJWT: queued (signIn), never refused', () async {
      final (s, hub) = await gw([]);
      final p = await s.addProject(name: 'SR 57-60');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11));
      pickupHooks.routeImage = (_) async => Uint8List.fromList([7, 7]);
      addTearDown(() => pickupHooks.routeImage = null);
      final pk = pm.Pickup(id: 'pkj', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id, photos: [pm.PickupPhoto(id: 'q1', bytes: [1, 2])]);
      hub.storageJwt = expClaim;
      late SendOutcome r;
      final logs = await logsOf(() async => r = await s.sendPickup(pk, proj));
      expect(r.error?.reason, SendFail.signIn);
      expect(s.outbox.where((o) => o.id == pk.id), hasLength(1), reason: 'queued for the retry after sign-in');
      expect(s.refusedFiles, isEmpty);
      expect(logs.where((l) => l.startsWith('Crete Pro file not filed')), isEmpty);
    });

    test('F6: 42501 on the picture uploads row: refused, rows still go, logged once, written again on the next send (P4, r5)', () async {
      final hub = _ThrowFileHub(const PostgrestException(message: 'new row violates row-level security policy for table "uploads"', code: '42501'));
      final (s, x) = await sampleWithPicture(hub);
      late SendOutcome r;
      final logs = await logsOf(() async => r = await s.sendSample(x));
      expect(r.error, isNull);
      expect(hub.rows.keys.where((k) => k.startsWith('concrete_sample|')), isNotEmpty);
      expect(hub.rows.keys.where((k) => k.startsWith('concrete_sample_review|')), isNotEmpty);
      expect(s.refusedFiles, hasLength(1));
      expect(logs.where((l) => l.startsWith('Crete Pro file not filed')), hasLength(1));
      x.truck = '1964';
      await s.sendSample(x);
      expect(hub.tries, 2, reason: 'r5 TEST EDIT E4: written again (was: 1)');
    });

    test('F7 (BB3-1): signed out on a sample picture: queued (signIn), never refused', () async {
      final hub = _ThrowFileHub(const SendError(SendFail.signIn, 'signed out'));
      final (s, x) = await sampleWithPicture(hub);
      final r = await s.sendSample(x);
      expect(r.error?.reason, SendFail.signIn);
      expect(s.outbox.where((o) => o.id == x.id), hasLength(1));
      expect(s.refusedFiles, isEmpty);
    });

    for (final (label, err, want) in [
      ('signed out', const SendError(SendFail.signIn, 'signed out'), SendFail.signIn),
      ('no signal', const SocketException('Failed host lookup: hub'), SendFail.offline),
    ]) {
      test('F7 (BB3-2/BB3-3): $label on a pickup file: the pickup is queued (${want.name}), never refused', () async {
        SharedPreferences.setMockInitialValues({});
        final hub = _ThrowFileHub(err);
        final s = testStore(hub: hub);
        final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
        final d = await s.addDay(p, date: DateTime(2026, 12, 11));
        d.woNumber = 'WO1-26-31678';
        final pk = pm.Pickup(id: 'pkb', projectId: 'pp1', title: 'T', workOrder: 'WO1-26-31678', dayId: d.id, photos: [pm.PickupPhoto(id: 'q1', bytes: [1, 2])]);
        final r = await s.sendPickup(pk, proj);
        expect(r.error?.reason, want);
        expect(s.outbox.where((o) => o.id == pk.id), hasLength(1), reason: 'queued for the retry');
        expect(s.refusedFiles, isEmpty);
      });
    }

    test('F7 (BB3-4): a refused picture that is retaken (new bytes) is tried again', () async {
      final hub = _RefuseFilesOnce();
      final (s, x) = await sampleWithPicture(hub);
      expect((await s.sendSample(x)).error, isNull);
      expect(hub.tries, 1);
      expect(s.refusedFiles, hasLength(1));
      // Retaken: same picture slot, new bytes.
      File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([9, 9, 9, 9]);
      x.truck = '1964';
      expect((await s.sendSample(x)).error, isNull);
      expect(hub.tries, 2, reason: 'the retaken picture goes again');
      expect(x.photos.single.hubPath, isNotEmpty);
    });
  });

  group('r5 R5-1/R5-2 one rule for refused files: held, written again on every later send', () {
    Future<List<String>> logsOf5(Future<void> Function() body) async {
      final logs = <String>[];
      final old = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) {
        if (m != null) logs.add(m);
      };
      try {
        await body();
      } finally {
        debugPrint = old;
      }
      return logs;
    }

    const rls = {'code': '42501', 'message': 'new row violates row-level security policy for table "uploads"', 'details': null, 'hint': null};
    Iterable<String> moveCalls(HttpFakeHub h) => h.log.where((l) => l.contains('/move'));
    Iterable<String> fileWrites(HttpFakeHub h, String path) => h.log.where((l) => l == 'POST /storage/v1/object/uploads/$path');
    DateTime later(int min) => DateTime.now().add(Duration(minutes: min));

    for (final project in [true, false]) {
      for (final where in ['upload', 'row write']) {
        final tag = '42501 on the $where, ${project ? 'with' : 'no'} project';
        test('R5-1 sample picture, $tag: logged once, held and pending, then filed by a fresh write with 1 row', () async {
          final (s, hub) = await gw(project ? [_wo] : []);
          final p = await s.addProject(name: 'SR 57-60', number: project ? '230383.1' : '');
          final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: project ? 'WO1-26-31678' : '');
          final x = await s.addSample(d);
          x.truck = '1963';
          final phone = File('${s.documentsDir!.path}/t.jpg')..writeAsBytesSync([1, 2, 3]);
          x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
          if (where == 'upload') {
            hub.refuseUpload.add('truck_ticket');
          } else {
            hub.rowWriteFail = true;
          }
          late SendOutcome r;
          final l1 = await logsOf5(() async => r = await s.sendSample(x));
          expect(r.error, isNull, reason: 'a refused file never holds the send');
          expect(r.sent, 1);
          expect(rows(hub, 'concrete_sample'), hasLength(1), reason: 'the rows still go');
          expect(l1.where((l) => l.startsWith('Crete Pro file not filed')), hasLength(1));
          expect(s.refusedFiles, hasLength(1), reason: 'held');
          expect(s.outbox.where((o) => o.id == x.id).map((o) => o.lastError), [FieldStore.heldFileDetail], reason: 'pending');
          expect(s.needsAttention('sample', x.id), isFalse, reason: 'no badge');
          expect(phone.existsSync(), isTrue, reason: 'phone copy kept');
          // Still refused: written again, but not logged again.
          hub.log.clear();
          final l2 = await logsOf5(() => s.retryOutbox(now: later(2)));
          expect(hub.log.where((l) => l.startsWith('POST /storage/v1/object/uploads/')), isNotEmpty, reason: 'tried again, never skipped');
          expect(l2.where((l) => l.contains('not filed')), isEmpty, reason: 'a repeat refusal is not logged again');
          expect(s.refusedFiles, hasLength(1));
          expect(hub.uploads, isEmpty);
          // Refusal lifted: the next send (the queue retry, nothing edited) files it.
          hub.refuseUpload.clear();
          hub.rowWriteFail = false;
          hub.log.clear();
          final l3 = await logsOf5(() => s.retryOutbox(now: later(10)));
          final want = project ? 'co-1/pr-57/crete-pro-2026-12-11-${x.id}-truck_ticket.jpg' : 'co-1/unfiled/${HttpFakeHub.userId}/crete-pro-2026-12-11-${x.id}-truck_ticket.jpg';
          expect(hub.uploads.keys, [want], reason: 'exactly 1 row at the right path');
          expect(hub.uploads[want]!['project_id'], project ? 'pr-57' : isNull);
          expect(fileWrites(hub, want), hasLength(1), reason: 'a fresh write');
          expect(moveCalls(hub), isEmpty, reason: 'never relinked or moved aside');
          expect(hub.moves, isEmpty);
          expect(x.photos.single.hubPath, want);
          expect(s.refusedFiles, isEmpty, reason: 'held list cleared');
          expect(s.outbox.where((o) => o.id == x.id), isEmpty);
          expect((rows(hub, 'concrete_sample').single['details'] as Map)['photos'], {'truck_ticket': want});
          expect(l3.where((l) => l.contains('not filed')), isEmpty);
          expect(phone.existsSync(), isTrue, reason: 'Crete keeps the sample picture on the phone');
        });

        test('R5-1 pickup photo, $tag: logged once, held and pending, then filed by a fresh write with 1 row', () async {
          final (s, hub) = await gw(project ? [_wo] : []);
          final p = await s.addProject(name: 'SR 57-60', number: project ? '230383.1' : '');
          final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: project ? 'WO1-26-31678' : '');
          final pk = pm.Pickup(id: 'pkh', projectId: 'pp1', title: 'T', workOrder: project ? 'WO1-26-31678' : '', dayId: d.id, photos: [pm.PickupPhoto(id: 'q1', bytes: [1, 2])]);
          if (where == 'upload') {
            hub.refuseUpload.add('pickup-pkh');
          } else {
            hub.rowWriteFail = true;
          }
          late SendOutcome r;
          final l1 = await logsOf5(() async => r = await s.sendPickup(pk, proj));
          expect(r.error, isNull);
          expect(r.sent, 1);
          expect(rows(hub, 'pickup_request'), hasLength(1), reason: 'the request still goes');
          expect(l1.where((l) => l.startsWith('Crete Pro file not filed')), hasLength(1));
          expect(s.refusedFiles, hasLength(1));
          expect(s.outbox.where((o) => o.id == pk.id).map((o) => o.lastError), [FieldStore.heldFileDetail]);
          expect(s.needsAttention('pickup', pk.id), isFalse);
          hub.log.clear();
          final l2 = await logsOf5(() => s.retryOutbox(now: later(2)));
          expect(hub.log.where((l) => l.startsWith('POST /storage/v1/object/uploads/')), isNotEmpty);
          expect(l2.where((l) => l.contains('not filed')), isEmpty);
          expect(hub.uploads, isEmpty);
          hub.refuseUpload.clear();
          hub.rowWriteFail = false;
          hub.log.clear();
          await logsOf5(() => s.retryOutbox(now: later(10)));
          final want = project ? 'co-1/pr-57/crete-pro-pickup-pkh-photo-1.jpg' : 'co-1/unfiled/${HttpFakeHub.userId}/crete-pro-pickup-pkh-photo-1.jpg';
          expect(hub.uploads.keys, [want]);
          expect(hub.uploads[want]!['project_id'], project ? 'pr-57' : isNull);
          expect(fileWrites(hub, want), hasLength(1));
          expect(moveCalls(hub), isEmpty);
          expect(hub.moves, isEmpty);
          expect(s.refusedFiles, isEmpty);
          expect(s.outbox.where((o) => o.id == pk.id), isEmpty);
          expect(((rows(hub, 'pickup_request').single['details'] as Map)['photos'] as List).single['hub_path'], want);
        });
      }
    }

    test('R5-1: the held list and the pending entry survive a restart; the restarted app files it', () async {
      final (s, hub) = await gw([_wo]);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final x = await s.addSample(d);
      x.truck = '1963';
      File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      hub.refuseUpload.add('truck_ticket');
      await logsOf5(() => s.sendSample(x));
      await s.changed();
      final s2 = FieldStore(hub: s.hub, documentsDir: s.documentsDir, remote: RemoteService(), voice: VoiceEngine());
      await s2.load();
      expect(s2.refusedFiles, hasLength(1));
      expect(s2.outbox.map((o) => o.lastError), [FieldStore.heldFileDetail]);
      hub.refuseUpload.clear();
      await logsOf5(() => s2.retryOutbox(now: later(10)));
      expect(hub.uploads.keys, ['co-1/pr-57/crete-pro-2026-12-11-${x.id}-truck_ticket.jpg']);
      expect(s2.refusedFiles, isEmpty);
      expect(s2.outbox, isEmpty);
    });

    test('R5-1: Send again on a sample whose held picture is queued reports Sent, not a failure', () async {
      final (s, hub) = await gw([_wo]);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final a = await s.addSample(d);
      final b = await s.addSample(d);
      for (final (x, n) in [(a, 'a.jpg'), (b, 'b.jpg')]) {
        x.truck = '1963';
        File('${s.documentsDir!.path}/$n').writeAsBytesSync([1, 2, 3]);
        x.photos.add(FieldPhoto(id: 'ph-$n', kind: 'truck_ticket', path: n, name: n));
      }
      hub.refuseUpload.add('truck_ticket');
      await logsOf5(() => s.sendDay(d));
      expect(s.outbox.map((o) => o.lastError), [FieldStore.heldFileDetail, FieldStore.heldFileDetail]);
      a.truck = '1964';
      late SendOutcome r;
      await logsOf5(() async => r = await s.sendSample(a));
      expect(r.error, isNull);
      expect(r.sent, 1);
      expect(r.queued, 0);
    });

    test('R5-1: a held sample no longer on the phone leaves the queue', () async {
      final (s, hub) = await gw([_wo]);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final x = await s.addSample(d);
      x.truck = '1963';
      File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      hub.refuseUpload.add('truck_ticket');
      await logsOf5(() => s.sendSample(x));
      expect(s.outbox, hasLength(1));
      d.samples.remove(x);
      await logsOf5(() => s.retryOutbox(now: later(2)));
      expect(s.outbox, isEmpty, reason: 'no endless queue entry for a sample that is gone');
    });

    test('R5-1: retaken while held keeps one held entry per picture; back to the filed bytes clears it', () async {
      final (s, hub) = await gw([_wo]);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final x = await s.addSample(d);
      x.truck = '1963';
      final phone = File('${s.documentsDir!.path}/t.jpg')..writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      expect((await s.sendSample(x)).error, isNull);
      final filed = x.photos.single.hubPath;
      hub.refuseUpload.add('truck_ticket');
      phone.writeAsBytesSync([4, 5, 6]);
      x.truck = '1964';
      final l1 = await logsOf5(() => s.sendSample(x));
      phone.writeAsBytesSync([7, 8, 9]);
      x.truck = '1965';
      final l2 = await logsOf5(() => s.sendSample(x));
      expect([...l1, ...l2].where((l) => l.startsWith('Crete Pro file not filed')), hasLength(2), reason: 'new bytes are a new file');
      expect(s.refusedFiles, hasLength(1), reason: 'one held entry per picture');
      phone.writeAsBytesSync([1, 2, 3]);
      hub.refuseUpload.clear();
      await logsOf5(() => s.retryOutbox(now: later(10)));
      expect(s.refusedFiles, isEmpty, reason: 'the hub already has these bytes');
      expect(s.outbox, isEmpty);
      expect(hub.uploads.keys, [filed]);
    });

    test('R5-2 sample: 42501 on the relink row update leaves it held; lifted, the next send finishes the same row at the project path', () async {
      final (s, hub) = await gw([]);
      final p = await s.addProject(name: 'SR 57-60');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11));
      final x = await s.addSample(d);
      x.truck = '1963';
      final phone = File('${s.documentsDir!.path}/t.jpg')..writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      expect((await s.sendSample(x)).error, isNull);
      final first = x.photos.single.hubPath;
      expect(first, startsWith('co-1/unfiled/'));
      hub.workOrders = [Map<String, dynamic>.of(_wo)];
      await s.fillDayFromMaster(p, d, workOrderId: 'wo-31678', woNumber: 'WO1-26-31678');
      hub.log.clear();
      hub.rowUpdateFail = (rls, 403);
      final l1 = await logsOf5(() => s.retryOutbox(now: later(2)));
      final want = 'co-1/pr-57/crete-pro-2026-12-11-${x.id}-truck_ticket.jpg';
      expect(l1.where((l) => l.startsWith('Crete Pro file not filed')), hasLength(1));
      expect(s.refusedFiles, hasLength(1), reason: 'held, not refused for good');
      expect(x.photos.single.hubPath, first, reason: 'relink key kept');
      expect(hub.uploads.keys, [first]);
      expect(s.outbox.where((o) => o.id == x.id).map((o) => o.lastError), [FieldStore.heldFileDetail]);
      final l2 = await logsOf5(() => s.retryOutbox(now: later(4)));
      expect(l2.where((l) => l.contains('not filed')), isEmpty, reason: 'not logged again');
      hub.rowUpdateFail = null;
      hub.log.clear();
      await logsOf5(() => s.retryOutbox(now: later(10)));
      expect(hub.uploads.keys, [want], reason: 'the same row, now at the project path; no new row');
      expect(hub.uploads[want]!['project_id'], 'pr-57');
      expect(hub.log.where((l) => l == 'PATCH /rest/v1/uploads'), isNotEmpty, reason: 'the existing row is updated');
      expect(fileWrites(hub, want), hasLength(1), reason: 'file written again at the project path');
      expect(hub.moves.where((m) => m.contains('unfiled-')), isEmpty, reason: 'never moved aside');
      expect(hub.storage.where((k) => k.contains('truck_ticket')), [want]);
      expect(x.photos.single.hubPath, want);
      expect(s.refusedFiles, isEmpty);
      expect(s.outbox.where((o) => o.id == x.id), isEmpty);
      expect((rows(hub, 'concrete_sample').single['details'] as Map)['photos'], {'truck_ticket': want});
      expect(phone.existsSync(), isTrue);
    });

    test('R5-2 pickup: 42501 on the relink row update leaves it held; lifted, the next send finishes the same rows at the project path', () async {
      final (s, hub) = await gw([]);
      final p = await s.addProject(name: 'SR 57-60');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11));
      pickupHooks.routeImage = (_) async => Uint8List.fromList([7, 7]);
      addTearDown(() => pickupHooks.routeImage = null);
      final pk = pm.Pickup(id: 'pkf', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id, photos: [pm.PickupPhoto(id: 'q1', bytes: [1, 2])]);
      expect((await s.sendPickup(pk, proj)).error, isNull);
      expect(s.unfiledFiles, hasLength(2));
      final unfiledRows = hub.uploads.keys.toList();
      hub.workOrders = [Map<String, dynamic>.of(_wo)];
      await s.fillDayFromMaster(p, d, workOrderId: 'wo-31678', woNumber: 'WO1-26-31678');
      hub.log.clear();
      hub.rowUpdateFail = (rls, 403);
      final l1 = await logsOf5(() => s.retryOutbox(now: later(2)));
      expect(l1.where((l) => l.startsWith('Crete Pro file not filed')), hasLength(2));
      expect(s.refusedFiles, hasLength(2));
      expect(s.unfiledFiles, hasLength(2), reason: 'relink keys kept');
      expect(hub.uploads.keys, unfiledRows);
      expect(s.outbox.where((o) => o.id == pk.id).map((o) => o.lastError), [FieldStore.heldFileDetail]);
      final l2 = await logsOf5(() => s.retryOutbox(now: later(4)));
      expect(l2.where((l) => l.contains('not filed')), isEmpty);
      hub.rowUpdateFail = null;
      hub.log.clear();
      await logsOf5(() => s.retryOutbox(now: later(10)));
      const photo = 'co-1/pr-57/crete-pro-pickup-pkf-photo-1.jpg', route = 'co-1/pr-57/crete-pro-pickup-pkf-route.png';
      expect(hub.uploads.keys.toSet(), {photo, route}, reason: 'the same 2 rows, now at the project path; no new row');
      expect(fileWrites(hub, photo), hasLength(1));
      expect(fileWrites(hub, route), hasLength(1));
      expect(hub.moves.where((m) => m.contains('unfiled-')), isEmpty);
      expect(s.refusedFiles, isEmpty);
      expect(s.unfiledFiles, isEmpty);
      expect(s.outbox.where((o) => o.id == pk.id), isEmpty);
      expect((rows(hub, 'pickup_request').single['details'] as Map)['route_image'], route);
    });
  });

  group('r6 R6-1 held file whose phone copy is gone is dropped; R6-2 project added later while still refused', () {
    Future<List<String>> logsOf6(Future<void> Function() body) async {
      final logs = <String>[];
      final old = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) {
        if (m != null) logs.add(m);
      };
      try {
        await body();
      } finally {
        debugPrint = old;
      }
      return logs;
    }

    DateTime later6(int min) => DateTime.now().add(Duration(minutes: min));
    int rowWrites(HttpFakeHub h) => h.log.where((l) => (l.startsWith('POST ') || l.startsWith('PATCH ')) && l.contains('/rest/v1/')).length;
    int notFiled(List<String> l) => l.where((x) => x.startsWith('Crete Pro file not filed')).length;

    Future<(FieldStore, HttpFakeHub, FieldSample, File)> heldSample6() async {
      final (s, hub) = await gw([_wo]);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final x = await s.addSample(d);
      x.truck = '1963';
      final f = File('${s.documentsDir!.path}/t.jpg')..writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      hub.refuseUpload.add('truck_ticket');
      await logsOf6(() => s.sendSample(x));
      expect(s.refusedFiles, hasLength(1));
      expect(s.outbox.where((o) => o.id == x.id).map((o) => o.lastError), [FieldStore.heldFileDetail]);
      return (s, hub, x, f);
    }

    Future<void> checkDropped(FieldStore s, HttpFakeHub hub, String id) async {
      await logsOf6(() => s.retryOutbox(now: later6(10)));
      expect(s.refusedFiles, isEmpty, reason: 'held entry dropped');
      expect(s.outbox.where((o) => o.id == id), isEmpty, reason: 'item leaves the queue');
      hub.log.clear();
      for (final m in [20, 30, 40]) {
        await logsOf6(() => s.retryOutbox(now: later6(m)));
      }
      expect(rowWrites(hub), 0, reason: 'no more re-sends');
      expect(s.outbox, isEmpty);
    }

    test('R6-1 (a) sample: held picture removed from the sample', () async {
      final (s, hub, x, f) = await heldSample6();
      x.photos.clear();
      await checkDropped(s, hub, x.id);
      expect(f.existsSync(), isTrue, reason: 'no phone copy is deleted by the app');
    });

    test('R6-1 (b) sample: held picture phone file deleted (readPhoto null)', () async {
      final (s, hub, x, f) = await heldSample6();
      f.deleteSync();
      expect(x.photos, hasLength(1));
      await checkDropped(s, hub, x.id);
    });

    Future<(FieldStore, HttpFakeHub, pm.Pickup)> heldPickup6(String id, {bool route = false}) async {
      final (s, hub) = await gw([_wo]);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final pm.Pickup pk;
      if (route) {
        pickupHooks.routeImage = (_) async => Uint8List.fromList([7, 7]);
        addTearDown(() => pickupHooks.routeImage = null);
        pk = pm.Pickup(id: id, projectId: 'pp1', title: 'T', workOrder: 'WO1-26-31678', dayId: d.id);
        hub.refuseUpload.add('-route.png');
      } else {
        pk = pm.Pickup(id: id, projectId: 'pp1', title: 'T', workOrder: 'WO1-26-31678', dayId: d.id, photos: [pm.PickupPhoto(id: 'q1', bytes: [1, 2])]);
        hub.refuseUpload.add('-photo-1');
      }
      await logsOf6(() => s.sendPickup(pk, proj));
      expect(s.refusedFiles, hasLength(1));
      expect(s.outbox.where((o) => o.id == pk.id).map((o) => o.lastError), [FieldStore.heldFileDetail]);
      return (s, hub, pk);
    }

    test('R6-1 (c) pickup: held photo removed from the pickup', () async {
      final (s, hub, pk) = await heldPickup6('pk6c');
      pk.photos.clear();
      await checkDropped(s, hub, pk.id);
    });

    test('R6-1 (d) pickup: held photo bytes missing', () async {
      final (s, hub, pk) = await heldPickup6('pk6d');
      pk.photos.single.bytes = null;
      pk.photos.single.relativePath = null;
      await checkDropped(s, hub, pk.id);
    });

    test('R6-1 (e) pickup: held route picture no longer drawn', () async {
      final (s, hub, pk) = await heldPickup6('pk6e', route: true);
      pickupHooks.routeImage = (_) async => null;
      await checkDropped(s, hub, pk.id);
    });

    test('R6-1: offline during the picture loop drops nothing (held entry kept)', () async {
      final (s, hub, x, _) = await heldSample6();
      hub.refuseUpload.clear();
      // Signed-out / offline errors still stop the send before the prune.
      final (s2, hub2, y, _) = await heldSample6();
      hub2.storageJwt = 'jwt expired';
      final r = await logsOf6(() => s2.sendSample(y));
      expect(s2.refusedFiles, hasLength(1), reason: 'nothing pruned on an expired login');
      expect(r, isNotNull);
      expect(s.refusedFiles, hasLength(1));
    });

    test('R6-1: the pickup prune only drops this pickup files; another pickup held file stays held', () async {
      final (s, hub) = await gw([_wo]);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final a = pm.Pickup(id: 'pk6x', projectId: 'pp1', title: 'A', workOrder: 'WO1-26-31678', dayId: d.id, photos: [pm.PickupPhoto(id: 'q1', bytes: [1, 2])]);
      final b = pm.Pickup(id: 'pk6y', projectId: 'pp1', title: 'B', workOrder: 'WO1-26-31678', dayId: d.id, photos: [pm.PickupPhoto(id: 'q2', bytes: [3, 4])]);
      hub.refuseUpload.add('-photo-1');
      await logsOf6(() => s.sendPickup(a, proj));
      await logsOf6(() => s.sendPickup(b, proj));
      expect(s.refusedFiles, hasLength(2));
      a.photos.clear();
      await logsOf6(() => s.sendPickup(a, proj));
      expect(s.refusedFiles.where((k) => k.startsWith('pickup|crete-pro-pickup-pk6x-')), isEmpty, reason: 'A gone photo dropped');
      expect(s.refusedFiles.where((k) => k.startsWith('pickup|crete-pro-pickup-pk6y-')), hasLength(1), reason: 'B still held');
      expect(s.outbox.where((o) => o.id == b.id).map((o) => o.lastError), [FieldStore.heldFileDetail]);
      hub.refuseUpload.clear();
      await logsOf6(() => s.retryOutbox(now: later6(10)));
      expect(hub.uploads.keys, contains('co-1/pr-57/crete-pro-pickup-pk6y-photo-1.jpg'), reason: 'B is filed later');
      expect(s.refusedFiles, isEmpty);
    });

    for (final where in ['upload', 'row write']) {
      test('R6-2 sample, 42501 on the $where, no project, project added later while still refused: no 2nd log, then 1 row at the project path', () async {
        final (s, hub) = await gw([]);
        final p = await s.addProject(name: 'SR 57-60');
        final d = await s.addDay(p, date: DateTime(2026, 12, 11));
        final x = await s.addSample(d);
        x.truck = '1963';
        File('${s.documentsDir!.path}/t.jpg').writeAsBytesSync([1, 2, 3]);
        x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
        if (where == 'upload') {
          hub.refuseUpload.add('truck_ticket');
        } else {
          hub.rowWriteFail = true;
        }
        final l1 = await logsOf6(() => s.sendSample(x));
        expect(notFiled(l1), 1);
        expect(s.refusedFiles, hasLength(1));
        // Project added while the refusal is still active.
        hub.workOrders = [Map<String, dynamic>.of(_wo)];
        await s.fillDayFromMaster(p, d, workOrderId: 'wo-31678', woNumber: 'WO1-26-31678');
        final l2 = <String>[];
        for (final m in [2, 4, 6]) {
          l2.addAll(await logsOf6(() => s.retryOutbox(now: later6(m))));
        }
        x.truck = '1964';
        l2.addAll(await logsOf6(() => s.sendSample(x)));
        expect(notFiled(l2), 0, reason: 'no 2nd refusal log after the path changed');
        expect(s.refusedFiles, hasLength(1), reason: 'still held, one entry');
        expect(hub.uploads, isEmpty);
        // Refusal lifted.
        hub.refuseUpload.clear();
        hub.rowWriteFail = false;
        hub.log.clear();
        for (final m in [10, 12]) {
          await logsOf6(() => s.retryOutbox(now: later6(m)));
        }
        final want = 'co-1/pr-57/crete-pro-2026-12-11-${x.id}-truck_ticket.jpg';
        expect(hub.uploads.keys, [want], reason: '1 row at the project path');
        expect(hub.uploads[want]!['project_id'], 'pr-57');
        expect(hub.moves.where((m) => m.contains('unfiled-')), isEmpty);
        expect(s.refusedFiles, isEmpty);
        expect(s.outbox.where((o) => o.id == x.id), isEmpty);
        expect(x.photos.single.hubPath, want);
        expect((rows(hub, 'concrete_sample').single['details'] as Map)['photos'], {'truck_ticket': want});
      });

      test('R6-2 pickup, 42501 on the $where, no project, project added later while still refused: no 2nd log, then 1 row at the project path', () async {
        final (s, hub) = await gw([]);
        final p = await s.addProject(name: 'SR 57-60');
        final d = await s.addDay(p, date: DateTime(2026, 12, 11));
        final pk = pm.Pickup(id: 'pk6l', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id, photos: [pm.PickupPhoto(id: 'q1', bytes: [1, 2])]);
        if (where == 'upload') {
          hub.refuseUpload.add('pickup-pk6l');
        } else {
          hub.rowWriteFail = true;
        }
        final l1 = await logsOf6(() => s.sendPickup(pk, proj));
        expect(notFiled(l1), 1);
        expect(s.refusedFiles, hasLength(1));
        hub.workOrders = [Map<String, dynamic>.of(_wo)];
        await s.fillDayFromMaster(p, d, workOrderId: 'wo-31678', woNumber: 'WO1-26-31678');
        final l2 = <String>[];
        for (final m in [2, 4, 6]) {
          l2.addAll(await logsOf6(() async {
            s.pickupJobs[pk.id] = (pk, proj);
            await s.retryOutbox(now: later6(m));
          }));
        }
        l2.addAll(await logsOf6(() => s.sendPickup(pk, proj)));
        expect(notFiled(l2), 0, reason: 'no 2nd refusal log after the path changed');
        expect(s.refusedFiles, hasLength(1));
        expect(hub.uploads, isEmpty);
        hub.refuseUpload.clear();
        hub.rowWriteFail = false;
        for (final m in [10, 12]) {
          await logsOf6(() async {
            s.pickupJobs[pk.id] = (pk, proj);
            await s.retryOutbox(now: later6(m));
          });
        }
        const want = 'co-1/pr-57/crete-pro-pickup-pk6l-photo-1.jpg';
        expect(hub.uploads.keys, [want]);
        expect(hub.uploads[want]!['project_id'], 'pr-57');
        expect(hub.moves.where((m) => m.contains('unfiled-')), isEmpty);
        expect(s.refusedFiles, isEmpty);
        expect(s.outbox.where((o) => o.id == pk.id), isEmpty);
        expect(((rows(hub, 'pickup_request').single['details'] as Map)['photos'] as List).single['hub_path'], want);
      });
    }
  });
}

/// 1.0.0+18 r3 F4 (BeeBoop BB-B): a hub that refuses every file.
class _RefusingFileHub extends FakeHub {
  int tries = 0;
  @override
  Future<String> uploadFile(HubTarget target, String path, HubFile file) async {
    tries++;
    throw const SendError(SendFail.refused, 'file refused by hub');
  }
}

/// 1.0.0+18 r3: a hub that has no signal for files only (rows still go).
class _OfflineFileHub extends FakeHub {
  @override
  Future<String> uploadFile(HubTarget target, String path, HubFile file) async {
    throw const SocketException('Failed host lookup: hub');
  }
}

/// 1.0.0+18 r4: a hub whose file calls throw [err].
class _ThrowFileHub extends FakeHub {
  _ThrowFileHub(this.err);
  final Object err;
  int tries = 0;
  @override
  Future<String> uploadFile(HubTarget target, String path, HubFile file) async {
    tries++;
    throw err;
  }
}

/// 1.0.0+18 r4 (BB3-4): the first file call is refused, later ones go.
class _RefuseFilesOnce extends FakeHub {
  int tries = 0;
  @override
  Future<String> uploadFile(HubTarget target, String path, HubFile file) async {
    tries++;
    if (tries == 1) throw const SendError(SendFail.refused, 'file refused by hub');
    return super.uploadFile(target, path, file);
  }
}
