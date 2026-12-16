// r5 (Dec 11): Baily's r4 audit. M1 a pickup from an edited day goes where the
// day's WO says; S1 a pickup whose typed real WO isn't in Master is held;
// S2 the W0 form of a WO in Master is found. Real gateway, fake hub only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/models.dart' as pm;
import 'package:merk_field/remote/remote_service.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/voice/voice_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'http_fake_hub.dart';

const _dispatch = {'id': 'wo-d', 'project_id': 'pr-prado', 'wo_number': 'D-77'};
const _row9999 = {'id': 'wo-x', 'project_id': 'pr-x', 'wo_number': 'WO3-26-09999'};
const _zero9999 = {'id': 'wo-z', 'project_id': 'pr-x', 'wo_number': 'W03-26-09999'};
const _zeroLetter = {'id': 'wo-y', 'project_id': 'pr-x', 'wo_number': 'WO3-26-09999'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(SupabaseHubGateway, HttpFakeHub)> gateway(List<Map<String, dynamic>> wos) async {
    final hub = HttpFakeHub()..workOrders = wos;
    final c = hub.newClient();
    await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
    return (SupabaseHubGateway(client: c), hub);
  }

  /// Day linked to wo-d (D-77), then WO3-26-09999 typed on it.
  Future<(FieldStore, FieldProject, FieldDay, HttpFakeHub)> day(List<Map<String, dynamic>> wos, {String typed = 'WO3-26-09999'}) async {
    final (g, hub) = await gateway(wos);
    final store = FieldStore(hub: g, documentsDir: Directory.systemTemp.createTempSync('crete-r5'), remote: RemoteService(), voice: VoiceEngine());
    final p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: '26-0412');
    store.projects = [p];
    final d = await store.addDay(p, date: DateTime(2026, 12, 10));
    d
      ..notes = 'n'
      ..workOrderId = 'wo-d';
    await store.editDay(d, date: d.date, woNumber: typed);
    return (store, p, d, hub);
  }

  List<Object?> pickupWos(HttpFakeHub h) => [
    for (final x in h.tests)
      if (x['record_type'] == 'pickup_request') x['work_order_id'],
  ];
  final proj = pm.Project(id: 'pp1', name: 'Prado Dam Spillway');

  group('M1: pickup from an edited day', () {
    test("Baily's probe: day linked to wo-d, WO3-26-09999 typed and in Master, pickup WO blank -> the linked record (1.0.0+13)", () async {
      final (s, _, d, hub) = await day([_dispatch]);
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id);
      final r = await s.sendPickup(pk, proj);
      expect(r.error, isNull);
      expect(pickupWos(hub), ['wo-d']);
    });

    test('pickup WO comma-joined (tests with their own WOs) -> still the day\'s typed WO record', () async {
      final (s, _, d, hub) = await day([_dispatch]);
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: 'WO3-26-09999, WO3-26-00001', dayId: d.id);
      await s.sendPickup(pk, proj);
      expect(pickupWos(hub), ['wo-d']);
    });

    test('pickup WO stale (an older WO) -> the day\'s current typed WO record', () async {
      final (s, _, d, hub) = await day([
        _dispatch,
        {'id': 'wo-o', 'project_id': 'pr-x', 'wo_number': 'WO3-26-00001'},
      ]);
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: 'WO3-26-00001', dayId: d.id);
      await s.sendPickup(pk, proj);
      expect(pickupWos(hub), ['wo-d']);
    });

    test('day still on its linked WO: the pickup keeps the link', () async {
      final (s, _, d, hub) = await day([_dispatch], typed: 'D-77');
      d.woNumber = 'D-77';
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id);
      await s.sendPickup(pk, proj);
      expect(pickupWos(hub), ['wo-d']);
    });

    test('a pickup not made from a day keeps its own WO lookup', () async {
      final (g, hub) = await gateway([_row9999]);
      final s = FieldStore(hub: g, documentsDir: Directory.systemTemp.createTempSync('crete-r5'), remote: RemoteService(), voice: VoiceEngine());
      final pk = pm.Pickup(id: 'pk2', projectId: 'pp1', title: 'T', workOrder: 'WO3-26-09999');
      await s.sendPickup(pk, proj);
      expect(pickupWos(hub), ['wo-x']);
    });
  });

  group('S1: a pickup whose typed real WO is not in Master is held', () {
    test('1.0.0+13: from a linked day the pickup goes to the linked record, the typed WO is written onto it', () async {
      final (s, _, d, hub) = await day([_dispatch]);
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id);
      final r = await s.sendPickup(pk, proj);
      expect(r.error, isNull);
      expect(pickupWos(hub), ['wo-d']);
      expect(hub.woWrites, ['wo-d=WO3-26-09999']);
      expect(s.sentPickups, contains('pk1'));
    });

    test('1.0.0+13: from a day linked to a record with a different real WO: held, nothing written', () async {
      final (s, _, d, hub) = await day([_dispatch]);
      d.workOrderId = 'wo-x';
      await s.editDay(d, date: d.date, woNumber: 'WO3-26-00002');
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id);
      final r = await s.sendPickup(pk, proj);
      expect(r.error?.reason, SendFail.noWorkOrder);
      expect(hub.tests, isEmpty);
      expect(s.needsWorkOrder('pickup', 'pk1'), isTrue);
    });

    test('not from a day, typed real WO not in Master: held the same way', () async {
      final (g, hub) = await gateway([_dispatch]);
      final s = FieldStore(hub: g, documentsDir: Directory.systemTemp.createTempSync('crete-r5'), remote: RemoteService(), voice: VoiceEngine());
      final pk = pm.Pickup(id: 'pk3', projectId: 'pp1', title: 'T', workOrder: 'WO3-26-09999');
      final r = await s.sendPickup(pk, proj);
      expect(r.error?.reason, SendFail.noWorkOrder);
      expect(hub.tests, isEmpty);
      expect(s.sentPickups, isNot(contains('pk3')));
    });

    test('a pickup with no WO and no link still goes unlinked, as before', () async {
      final (g, hub) = await gateway([_dispatch]);
      final s = FieldStore(hub: g, documentsDir: Directory.systemTemp.createTempSync('crete-r5'), remote: RemoteService(), voice: VoiceEngine());
      final pk = pm.Pickup(id: 'pk4', projectId: 'pp1', title: 'T', workOrder: '');
      final r = await s.sendPickup(pk, proj);
      expect(r.error, isNull);
      expect(pickupWos(hub), [null]);
    });
  });

  group('S2 (1.0.0+13): a linked day goes to its record whatever form is typed', () {
    test('day typed W03-26-09999 on a Pending linked record: sent to it, the tidied WO written', () async {
      final (s, _, d, hub) = await day([_dispatch], typed: 'W03-26-09999');
      final r = await s.sendDay(d);
      expect(r.error, isNull);
      expect(hub.tests.firstWhere((x) => x['record_type'] == 'field_day_notes')['work_order_id'], 'wo-d');
      expect(hub.woWrites, ['wo-d=WO3-26-09999']);
    });

    test('linked record stores the zero form of the same WO: no change, sent to it', () async {
      final (s, _, d, hub) = await day([_zero9999]);
      d.workOrderId = 'wo-z';
      final r = await s.sendDay(d);
      expect(r.error, isNull);
      expect(hub.tests.single['work_order_id'], 'wo-z');
      expect(hub.woWrites, isEmpty);
    });
  });

  group('no Master link: the zero form is found the same way', () {
    test('Master stores W03-26-09999, typed WO3-26-09999: the target is that record', () async {
      final (g, _) = await gateway([_zero9999]);
      expect((await g.resolve(woNumber: 'WO3-26-09999')).workOrderId, 'wo-z');
    });

    test('Master stores WO3-26-09999, typed W03-26-09999: the target is that record', () async {
      final (g, _) = await gateway([_zeroLetter]);
      expect((await g.resolve(woNumber: 'W03-26-09999')).workOrderId, 'wo-y');
    });

    // 1.0.0+16 TEST EDIT (Chris, Dec 15 8:43 PM: "any app that needs this fix is approved"): not guessed, no longer held.
    test('both forms exist as two records on different projects: not guessed, sent unlinked (1.0.0+16)', () async {
      final (g, _) = await gateway([_zeroLetter, {..._zero9999, 'project_id': 'pr-other'}]);
      expect((await g.resolve(woNumber: 'WO3-26-09999')).workOrderId, isNull);
    });

    test('both forms exist on the same project and date: the oldest by created_at, then id (1.0.0+13 S2)', () async {
      final (g, _) = await gateway([
        {..._zero9999, 'created_at': '2026-12-02T00:00:00Z'},
        {..._zeroLetter, 'created_at': '2026-12-01T00:00:00Z'},
      ]);
      expect((await g.resolve(woNumber: 'WO3-26-09999')).workOrderId, 'wo-y');
    });

    // 1.0.0+16 TEST EDIT (Chris, Dec 15 8:43 PM: "any app that needs this fix is approved"): still not matched, no longer held.
    test('a 0 elsewhere in the number is not treated as an O', () async {
      final (g, _) = await gateway([
        {'id': 'wo-q', 'project_id': 'pr-x', 'wo_number': 'WO3-26-O9999'},
      ]);
      expect((await g.resolve(woNumber: 'WO3-26-09999')).workOrderId, isNull);
    });

    test('a pickup not from a day finds the zero form too', () async {
      final (g, hub) = await gateway([_zero9999]);
      final s = FieldStore(hub: g, documentsDir: Directory.systemTemp.createTempSync('crete-r5'), remote: RemoteService(), voice: VoiceEngine());
      await s.sendPickup(pm.Pickup(id: 'pk5', projectId: 'pp1', title: 'T', workOrder: 'WO3-26-09999'), proj);
      expect(pickupWos(hub), ['wo-z']);
    });
  });
}
