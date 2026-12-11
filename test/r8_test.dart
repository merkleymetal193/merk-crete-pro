// r8: Baily's r7 audit M1. A split pickup records each part's row key as soon
// as that part sends, so a partial send (one part held) followed by a WO edit,
// a move to a third WO, or a delete leaves no duplicate or orphan rows.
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

const _a = {'id': 'wo-a', 'project_id': 'pr-a', 'wo_number': 'WO3-26-03715'};
const _b = {'id': 'wo-b', 'project_id': 'pr-b', 'wo_number': 'WO3-26-03716'};
const _c = {'id': 'wo-c', 'project_id': 'pr-c', 'wo_number': 'WO3-26-03717'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final proj = pm.Project(id: 'pp1', name: 'Prado Dam Spillway');

  /// A Pending day with no Master link, one test per entry of [wos], and a
  /// pickup from that day holding those tests.
  Future<(FieldStore, FieldDay, HttpFakeHub, pm.Pickup)> setup(List<Map<String, dynamic>> masters, List<String> wos) async {
    final hub = HttpFakeHub()..workOrders = masters;
    final c = hub.newClient();
    await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
    final s = FieldStore(
      hub: SupabaseHubGateway(client: c),
      documentsDir: Directory.systemTemp.createTempSync('crete-r8'),
      remote: RemoteService(),
      voice: VoiceEngine(),
    );
    final p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: '26-0412');
    s.projects = [p];
    final d = await s.addDay(p, date: DateTime(2026, 12, 10));
    d.notes = 'n';
    final samples = <pm.Sample>[];
    for (var i = 0; i < wos.length; i++) {
      final t = await s.addSample(d);
      t.woNumber = wos[i];
      samples.add(pm.Sample(id: 's$i', testId: t.id, sets: 1, perSet: 1, mixId: 'M$i'));
    }
    final pickup = pm.Pickup(
      id: 'pk1',
      projectId: 'pp1',
      title: 'T',
      dayId: d.id,
      samples: samples,
      photos: [pm.PickupPhoto(id: 'ph1', bytes: [1, 2, 3], name: 'a.jpg')],
    );
    return (s, d, hub, pickup);
  }

  List<Map<String, dynamic>> rows(HttpFakeHub h) => [for (final t in h.tests) if (t['record_type'] == 'pickup_request') t];
  List keys(HttpFakeHub h) => [for (final r in rows(h)) (r['details'] as Map)['test_key']];

  /// A on WO A (in Master), B on WO B (not in Master): A sends, B is held.
  Future<(FieldStore, FieldDay, HttpFakeHub, pm.Pickup)> partial() async {
    final (s, d, hub, pk) = await setup([_a], ['WO3-26-03715', 'WO3-26-03716']);
    final r = await s.sendPickup(pk, proj);
    expect(r.error?.reason, SendFail.noWorkOrder);
    expect(keys(hub), ['pickup-pk1-WO3-26-03715']);
    return (s, d, hub, pk);
  }

  test("Baily (a): partial send, then the samples are edited onto one WO: the old part row goes, 1 row left", () async {
    final (s, d, hub, pk) = await partial();
    d.samples.last.woNumber = 'WO3-26-03715';
    expect((await s.sendPickup(pk, proj)).error, isNull);
    expect(keys(hub), ['pickup-pk1']);
    expect(rows(hub).single['work_order_id'], 'wo-a');
  });

  test("Baily (a): partial send, then both samples move to a third WO: the old part row goes, 1 row left", () async {
    final (s, d, hub, pk) = await partial();
    hub.workOrders = [_a, _c];
    for (final t in d.samples) {
      t.woNumber = 'WO3-26-03717';
    }
    expect((await s.sendPickup(pk, proj)).error, isNull);
    expect(keys(hub), ['pickup-pk1']);
    expect(rows(hub).single['work_order_id'], 'wo-c');
  });

  test('partial send, then the samples move to two other WOs: the old part row goes, 2 rows left', () async {
    final (s, d, hub, pk) = await partial();
    hub.workOrders = [_b, _c];
    d.samples.first.woNumber = 'WO3-26-03717';
    expect((await s.sendPickup(pk, proj)).error, isNull);
    expect(keys(hub).toSet(), {'pickup-pk1-WO3-26-03716', 'pickup-pk1-WO3-26-03717'});
  });

  test("Baily (b): partial send, then the pickup is deleted: the sent part's row goes too", () async {
    final (s, _, hub, _) = await partial();
    await s.deletePickupFromHub('pk1');
    expect(rows(hub), isEmpty);
    expect(s.pickupKeys, isEmpty);
  });

  test('partial send, B appears in Master, retry: both parts, no duplicates; delete removes both', () async {
    final (s, _, hub, _) = await partial();
    hub.workOrders = [_a, _b];
    await s.retryOutbox(now: DateTime.now().add(const Duration(hours: 2)));
    expect(keys(hub).toSet(), {'pickup-pk1-WO3-26-03715', 'pickup-pk1-WO3-26-03716'});
    await s.retryOutbox(now: DateTime.now().add(const Duration(hours: 3)));
    expect(rows(hub).length, 2);
    await s.deletePickupFromHub('pk1');
    expect(rows(hub), isEmpty);
  });

  test('whole first, then a partial split: the earlier whole row is remembered and a delete removes everything', () async {
    final (s, d, hub, pk) = await setup([_a], ['WO3-26-03715', 'WO3-26-03715']);
    expect((await s.sendPickup(pk, proj)).error, isNull);
    expect(keys(hub), ['pickup-pk1']);
    d.samples.last.woNumber = 'WO3-26-03716';
    expect((await s.sendPickup(pk, proj)).error?.reason, SendFail.noWorkOrder);
    await s.deletePickupFromHub('pk1');
    expect(rows(hub), isEmpty);
  });
}
