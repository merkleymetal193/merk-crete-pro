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
    test('typed real WO that is its own Master record: the target is that record', () async {
      final (g, hub) = await gateway([_dispatch, _row9999]);
      final t = await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999');
      expect(t.workOrderId, 'wo-x');
      expect(t.projectId, 'pr-x');
      expect(hub.woLookups, ['id=wo-d', 'wo_number=WO3-26-09999', 'wo_number=W03-26-09999'], reason: 'r5: the zero form is checked too');
    });

    test('typed real WO not in Master: held as Needs a Master work order', () async {
      final (g, _) = await gateway([_dispatch]);
      await expectLater(g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999'), throwsA(isA<SendError>().having((e) => e.reason, 'reason', SendFail.noWorkOrder)));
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

    test('typed real WO that exists: the notes row goes to wo-x', () async {
      final (store, _, d, hub) = await day([_dispatch, _row9999]);
      final r = await store.sendDay(d);
      expect(r.error, isNull);
      final row = hub.tests.firstWhere((x) => x['record_type'] == 'field_day_notes');
      expect(row['work_order_id'], 'wo-x');
      expect(d.woNumber, 'WO3-26-09999');
    });

    test('typed real WO not in Master: nothing is written and the day shows Needs a Master work order', () async {
      final (store, _, d, hub) = await day([_dispatch]);
      final r = await store.sendDay(d);
      expect(r.error?.reason, SendFail.noWorkOrder);
      expect(hub.tests, isEmpty);
      expect(store.needsWorkOrder('daynotes', d.id), isTrue);
    });
  });
}
