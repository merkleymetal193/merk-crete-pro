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
    test("Baily's probe: day linked to wo-d, WO3-26-09999 typed and in Master, pickup WO blank -> the WO3-26-09999 record", () async {
      final (s, _, d, hub) = await day([_dispatch, _row9999]);
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id);
      final r = await s.sendPickup(pk, proj);
      expect(r.error, isNull);
      expect(pickupWos(hub), ['wo-x']);
    });

    test('pickup WO comma-joined (tests with their own WOs) -> still the day\'s typed WO record', () async {
      final (s, _, d, hub) = await day([_dispatch, _row9999]);
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: 'WO3-26-09999, WO3-26-00001', dayId: d.id);
      await s.sendPickup(pk, proj);
      expect(pickupWos(hub), ['wo-x']);
    });

    test('pickup WO stale (an older WO) -> the day\'s current typed WO record', () async {
      final (s, _, d, hub) = await day([
        _dispatch,
        _row9999,
        {'id': 'wo-o', 'project_id': 'pr-x', 'wo_number': 'WO3-26-00001'},
      ]);
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: 'WO3-26-00001', dayId: d.id);
      await s.sendPickup(pk, proj);
      expect(pickupWos(hub), ['wo-x']);
    });

    test('day still on its linked WO: the pickup keeps the link', () async {
      final (s, _, d, hub) = await day([_dispatch, _row9999], typed: 'D-77');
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
    test('from a day: nothing written, not marked sent, queued as no work order, sent when the WO shows up', () async {
      final (s, _, d, hub) = await day([_dispatch]);
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id);
      final r = await s.sendPickup(pk, proj);
      expect(r.error?.reason, SendFail.noWorkOrder);
      expect(r.queued, 1);
      expect(hub.tests, isEmpty);
      expect(s.sentPickups, isNot(contains('pk1')));
      expect(s.needsWorkOrder('pickup', 'pk1'), isTrue);
      hub.workOrders = [_dispatch, _row9999];
      expect(await s.retryOutbox(), 1);
      expect(pickupWos(hub), ['wo-x']);
      expect(s.sentPickups, contains('pk1'));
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

  group('S2: W0 and WO forms of the same WO', () {
    test('Master stores W03-26-09999, day typed WO3-26-09999: sent to that record', () async {
      final (s, _, d, hub) = await day([_dispatch, _zero9999]);
      final r = await s.sendDay(d);
      expect(r.error, isNull);
      expect(hub.tests.firstWhere((x) => x['record_type'] == 'field_day_notes')['work_order_id'], 'wo-z');
    });

    test('Master stores WO3-26-09999, day typed W03-26-09999: sent to that record', () async {
      final (s, _, d, hub) = await day([_dispatch, _zeroLetter], typed: 'W03-26-09999');
      final r = await s.sendDay(d);
      expect(r.error, isNull);
      expect(hub.tests.firstWhere((x) => x['record_type'] == 'field_day_notes')['work_order_id'], 'wo-y');
    });

    test('both forms exist as two different records: held, nothing written', () async {
      final (s, _, d, hub) = await day([_dispatch, _zeroLetter, _zero9999]);
      final r = await s.sendDay(d);
      expect(r.error?.reason, SendFail.noWorkOrder);
      expect(hub.tests, isEmpty);
    });

    test('a 0 elsewhere in the number is not treated as an O', () async {
      final (s, _, d, hub) = await day([
        _dispatch,
        {'id': 'wo-q', 'project_id': 'pr-x', 'wo_number': 'WO3-26-O9999'},
      ]);
      final r = await s.sendDay(d);
      expect(r.error?.reason, SendFail.noWorkOrder);
      expect(hub.tests, isEmpty);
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

    test('both forms exist as two different records: held', () async {
      final (g, _) = await gateway([_zeroLetter, _zero9999]);
      await expectLater(g.resolve(woNumber: 'WO3-26-09999'), throwsA(isA<SendError>().having((e) => e.reason, 'reason', SendFail.noWorkOrder)));
    });

    test('a 0 elsewhere in the number is not treated as an O', () async {
      final (g, _) = await gateway([
        {'id': 'wo-q', 'project_id': 'pr-x', 'wo_number': 'WO3-26-O9999'},
      ]);
      await expectLater(g.resolve(woNumber: 'WO3-26-09999'), throwsA(isA<SendError>().having((e) => e.reason, 'reason', SendFail.noWorkOrder)));
    });

    test('a pickup not from a day finds the zero form too', () async {
      final (g, hub) = await gateway([_zero9999]);
      final s = FieldStore(hub: g, documentsDir: Directory.systemTemp.createTempSync('crete-r5'), remote: RemoteService(), voice: VoiceEngine());
      await s.sendPickup(pm.Pickup(id: 'pk5', projectId: 'pp1', title: 'T', workOrder: 'WO3-26-09999'), proj);
      expect(pickupWos(hub), ['wo-z']);
    });
  });
}
