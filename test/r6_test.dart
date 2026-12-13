// r6: Baily's r5 audit S-A. A pickup made from a day writes the day's typed WO
// as its work_order_number, so the row's WO matches the record it is linked to.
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
const _row0001 = {'id': 'wo-o', 'project_id': 'pr-x', 'wo_number': 'WO3-26-00001'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final proj = pm.Project(id: 'pp1', name: 'Prado Dam Spillway');

  Future<(FieldStore, FieldDay, HttpFakeHub)> day(List<Map<String, dynamic>> wos, {String typed = 'WO3-26-09999'}) async {
    final hub = HttpFakeHub()..workOrders = wos;
    final c = hub.newClient();
    await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
    final s = FieldStore(
      hub: SupabaseHubGateway(client: c),
      documentsDir: Directory.systemTemp.createTempSync('crete-r6'),
      remote: RemoteService(),
      voice: VoiceEngine(),
    );
    final p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: '26-0412');
    s.projects = [p];
    final d = await s.addDay(p, date: DateTime(2026, 12, 10));
    d
      ..notes = 'n'
      ..workOrderId = 'wo-d';
    await s.editDay(d, date: d.date, woNumber: typed);
    return (s, d, hub);
  }

  Map<String, dynamic> row(HttpFakeHub h) => h.tests.firstWhere((x) => x['record_type'] == 'pickup_request');

  for (final pw in ['', 'WO3-26-00001', 'WO3-26-09999, WO3-26-00001', 'Pending']) {
    test("Baily's probe: pickup WO [$pw], day typed WO3-26-09999: row linked to wo-d (1.0.0+13: the day's link) says WO3-26-09999", () async {
      final (s, d, hub) = await day([_dispatch, _row0001]);
      await s.sendPickup(pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: pw, dayId: d.id), proj);
      expect(row(hub)['work_order_id'], 'wo-d');
      expect((row(hub)['details'] as Map)['work_order_number'], 'WO3-26-09999');
    });
  }

  test('day typed in the zero form: the row says the tidied WO', () async {
    final (s, d, hub) = await day([_dispatch], typed: 'W03-26-09999');
    await s.sendPickup(pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id), proj);
    expect(row(hub)['work_order_id'], 'wo-d');
    expect((row(hub)['details'] as Map)['work_order_number'], 'WO3-26-09999');
  });

  test('a pickup not made from a day keeps its own WO on the row (no work_order_number added)', () async {
    final hub = HttpFakeHub()..workOrders = [_row9999];
    final c = hub.newClient();
    await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
    final s = FieldStore(
      hub: SupabaseHubGateway(client: c),
      documentsDir: Directory.systemTemp.createTempSync('crete-r6'),
      remote: RemoteService(),
      voice: VoiceEngine(),
    );
    await s.sendPickup(pm.Pickup(id: 'pk2', projectId: 'pp1', title: 'T', workOrder: 'WO3-26-09999'), proj);
    expect(row(hub)['work_order_id'], 'wo-x');
    expect((row(hub)['details'] as Map).containsKey('work_order_number'), isFalse);
  });
}
