// r4 (Dec 11, Chris approved): a send never goes to a Master record whose WO
// differs from the WO shown (Baily's probe D). Runs the real hub gateway
// against a fake hub (no network, never the production hub).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/voice/voice_engine.dart';
import 'package:merk_field/remote/remote_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:io';

import 'http_fake_hub.dart';

const _dispatch = {'id': 'wo-d', 'project_id': 'pr-prado', 'wo_number': 'D-77'};
const _row9999 = {'id': 'wo-x', 'project_id': 'pr-x', 'wo_number': 'WO3-26-09999'};
const _row3715 = {'id': 'wo-3715', 'project_id': 'pr-prado', 'wo_number': 'WO3-26-03715'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(SupabaseHubGateway, HttpFakeHub)> gateway(List<Map<String, dynamic>> wos) async {
    final hub = HttpFakeHub()..workOrders = wos;
    final c = hub.newClient();
    await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
    return (SupabaseHubGateway(client: c), hub);
  }

  group('gateway: linked record vs typed WO (probe D)', () {
// 1.0.0+13 (Chris approved): a linked day keeps its link and sends to that record.
    test('typed real WO, linked record Pending: sent to the linked record, typed WO written onto it', () async {
      final (g, hub) = await gateway([_dispatch]);
      final t = await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999');
      expect(t.workOrderId, 'wo-d');
      expect(t.projectId, 'pr-prado');
      expect(hub.woLookups, ['id=wo-d', 'wo_number~%3-26-09999%'], reason: '1.0.0+13 review: checks no other record has the WO');
      expect(hub.woWrites, ['wo-d=WO3-26-09999']);
      expect(hub.workOrders!.first['wo_number'], 'WO3-26-09999');
    });

    test('typed real WO not in Master, linked record Pending: still the linked record', () async {
      final (g, hub) = await gateway([_dispatch]);
      expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d');
      expect(hub.woWrites, ['wo-d=WO3-26-09999']);
    });

    // 1.0.0+18 r2 (BeeBoop under Chris, Dec 16): the hold test that was here
    // is replaced (approved hold-test edit): a different real WO never holds.
    test('linked record already has a different real WO: 1.0.0+18 r2 not held, sent to the linked record, nothing written', () async {
      final (g, hub) = await gateway([_row3715, _row9999]);
      expect((await g.resolve(workOrderId: 'wo-3715', woNumber: 'WO3-26-09999')).workOrderId, 'wo-3715');
      expect(hub.woWrites, isEmpty);
    });

    test('typed WO the same as the linked record (any case): link kept, one lookup', () async {
      final (g, hub) = await gateway([_row3715]);
      final t = await g.resolve(workOrderId: 'wo-3715', woNumber: 'wo3-26-03715');
      expect(t.workOrderId, 'wo-3715');
      expect(hub.woLookups, ['id=wo-3715']);
    });

    test('typed text that is not a real WO (Pending): the link is kept', () async {
      final (g, _) = await gateway([_dispatch]);
      final t = await g.resolve(workOrderId: 'wo-d', woNumber: '3715');
      expect(t.workOrderId, 'wo-d');
    });

    test('no link: the typed WO is looked up as before', () async {
      final (g, _) = await gateway([_row9999]);
      final t = await g.resolve(woNumber: 'WO3-26-09999');
      expect(t.workOrderId, 'wo-x');
    });
  });

  group('store: a day send goes to the record whose WO is shown', () {
    Future<(FieldStore, FieldProject, FieldDay, HttpFakeHub)> day(List<Map<String, dynamic>> wos) async {
      final (g, hub) = await gateway(wos);
      final store = FieldStore(hub: g, documentsDir: Directory.systemTemp.createTempSync('crete-r4'), remote: RemoteService(), voice: VoiceEngine());
      final p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: '26-0412');
      store.projects = [p];
      final d = await store.addDay(p, date: DateTime(2026, 12, 10));
      d
        ..notes = 'Pour went well'
        ..workOrderId = 'wo-d';
      await store.editDay(d, date: d.date, woNumber: 'WO3-26-09999');
      return (store, p, d, hub);
    }

    test('typed real WO (also its own record): the link is kept and the notes row goes to the linked wo-d', () async {
      final (store, _, d, hub) = await day([_dispatch]);
      expect(d.workOrderId, 'wo-d', reason: '1.0.0+13: editDay keeps the link');
      final r = await store.sendDay(d);
      expect(r.error, isNull);
      final row = hub.tests.firstWhere((x) => x['record_type'] == 'field_day_notes');
      expect(row['work_order_id'], 'wo-d');
      expect(d.woNumber, 'WO3-26-09999');
      expect(hub.woWrites, ['wo-d=WO3-26-09999']);
    });

    test('typed real WO not in Master: sent to the linked wo-d and the WO is written onto it', () async {
      final (store, _, d, hub) = await day([_dispatch]);
      final r = await store.sendDay(d);
      expect(r.error, isNull);
      expect(hub.tests.single['work_order_id'], 'wo-d');
      expect(store.needsWorkOrder('daynotes', d.id), isFalse);
    });
  });
}
