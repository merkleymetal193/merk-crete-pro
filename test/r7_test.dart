// r7: Baily's r5 audit S-B (Chris approved Dec 11). A pickup made from a day
// with no real typed WO goes by its samples' WOs: one WO, the pickup goes to
// it; several WOs, one pickup per WO (own samples, copied photos), each
// resolved, held and retried on its own; no valid WO, unlinked as before.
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final proj = pm.Project(id: 'pp1', name: 'Prado Dam Spillway');

  /// A day with no typed WO (Pending) and no Master link, with one test per
  /// entry of [wos] (each test's own typed WO, '' for none).
  Future<(FieldStore, FieldDay, HttpFakeHub, pm.Pickup)> setup(List<Map<String, dynamic>> masters, List<String> wos, {String dayWo = ''}) async {
    final hub = HttpFakeHub()..workOrders = masters;
    final c = hub.newClient();
    await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
    final s = FieldStore(
      hub: SupabaseHubGateway(client: c),
      documentsDir: Directory.systemTemp.createTempSync('crete-r7'),
      remote: RemoteService(),
      voice: VoiceEngine(),
    );
    final p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: '26-0412');
    s.projects = [p];
    final d = await s.addDay(p, date: DateTime(2026, 12, 10));
    d.notes = 'n';
    if (dayWo.isNotEmpty) await s.editDay(d, date: d.date, woNumber: dayWo);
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
      workOrder: wos.where((w) => w.isNotEmpty).toSet().join(', '),
      dayId: d.id,
      samples: samples,
      photos: [pm.PickupPhoto(id: 'ph1', bytes: [1, 2, 3], name: 'a.jpg')],
    );
    return (s, d, hub, pickup);
  }

  List<Map<String, dynamic>> rows(HttpFakeHub h) => [for (final t in h.tests) if (t['record_type'] == 'pickup_request') t];
  Map<String, dynamic> det(Map<String, dynamic> r) => r['details'] as Map<String, dynamic>;
  List ids(Map<String, dynamic> r) => [for (final x in det(r)['samples'] as List) (x as Map)['id']];
  Map<String, dynamic> byWo(HttpFakeHub h, String wo) => rows(h).firstWhere((r) => det(r)['work_order_number'] == wo);

  test('same WO on every sample: the whole pickup goes to that WO (resolve, link, row WO)', () async {
    final (s, _, hub, pk) = await setup([_a, _b], ['WO3-26-03715', 'wo3-26-03715', 'WO3-26-03715']);
    final r = await s.sendPickup(pk, proj);
    expect(r.error, isNull);
    final all = rows(hub);
    expect(all.length, 1);
    expect(all.single['work_order_id'], 'wo-a');
    expect(det(all.single)['work_order_number'], 'WO3-26-03715');
    expect(det(all.single)['test_key'], 'pickup-pk1');
    expect(ids(all.single), ['s0', 's1', 's2']);
    expect(det(all.single)['total_cylinders'], 3);
    expect(s.sentPickups, contains('pk1'));
    expect(s.outbox, isEmpty);
    expect(hub.uploads.length, 1);
  });

  test('mixed WOs split: 3 on WO3-26-03715 and 2 on WO3-26-03716 make two pickups, each with its own samples and photos', () async {
    final (s, _, hub, pk) = await setup([_a, _b], ['WO3-26-03715', 'WO3-26-03716', 'WO3-26-03715', 'WO3-26-03716', 'WO3-26-03715']);
    final r = await s.sendPickup(pk, proj);
    expect(r.error, isNull);
    expect(rows(hub).length, 2);
    final a = byWo(hub, 'WO3-26-03715');
    final b = byWo(hub, 'WO3-26-03716');
    expect(a['work_order_id'], 'wo-a');
    expect(b['work_order_id'], 'wo-b');
    expect(ids(a), ['s0', 's2', 's4']);
    expect(ids(b), ['s1', 's3']);
    expect(det(a)['total_cylinders'], 3);
    expect(det(b)['total_cylinders'], 2);
    expect(det(a)['test_key'], isNot(det(b)['test_key']));
    // Each part has its own copy of the photo, under its own WO's project.
    expect(det(a)['photos'], hasLength(1));
    expect(det(b)['photos'], hasLength(1));
    expect(det(a)['photos'][0]['hub_path'], isNot(det(b)['photos'][0]['hub_path']));
    expect(hub.uploads.length, 2);
    expect(det(a)['report_text'], contains('Work order: WO3-26-03715'));
    expect(det(b)['report_text'], contains('Work order: WO3-26-03716'));
    expect(s.sentPickups, contains('pk1'));
    expect(s.outbox, isEmpty);
  });

  test('one WO missing from Master: that part is held ("Needs a Master work order") while the other sends; retry has no duplicates', () async {
    final (s, _, hub, pk) = await setup([_a], ['WO3-26-03715', 'WO3-26-03716', 'WO3-26-03715']);
    final r = await s.sendPickup(pk, proj);
    expect(r.error?.reason, SendFail.noWorkOrder);
    expect(rows(hub).length, 1);
    expect(rows(hub).single['work_order_id'], 'wo-a');
    expect(ids(rows(hub).single), ['s0', 's2']);
    expect(s.outbox.where((o) => o.kind == 'pickup').length, 1);
    expect(s.outbox.single.lastError, SendFail.noWorkOrder.name);
    expect(s.sentPickups, isNot(contains('pk1')));
    expect(hub.uploads.length, 1);
    // Still not in Master: retrying changes nothing.
    await s.retryOutbox(now: DateTime.now().add(const Duration(hours: 1)));
    expect(rows(hub).length, 1);
    // It shows up in Master: one retry sends it.
    hub.workOrders = [_a, _b];
    await s.retryOutbox(now: DateTime.now().add(const Duration(hours: 2)));
    expect(rows(hub).length, 2);
    expect(byWo(hub, 'WO3-26-03716')['work_order_id'], 'wo-b');
    expect(ids(byWo(hub, 'WO3-26-03716')), ['s1']);
    expect(s.outbox, isEmpty);
    expect(s.sentPickups, contains('pk1'));
    // More retries and a resend make no duplicates.
    await s.retryOutbox(now: DateTime.now().add(const Duration(hours: 3)));
    await s.sendPickup(pk, proj);
    expect(rows(hub).length, 2);
    expect(hub.uploads.length, 2);
  });

  test('zero form: Master stores W03-… for a WO3-… typed on the samples', () async {
    final (s, _, hub, pk) = await setup([
      {'id': 'wo-z', 'project_id': 'pr-z', 'wo_number': 'W03-26-03715'},
      _b,
    ], ['WO3-26-03715', 'WO3-26-03715']);
    final r = await s.sendPickup(pk, proj);
    expect(r.error, isNull);
    expect(rows(hub).single['work_order_id'], 'wo-z');
    expect(det(rows(hub).single)['work_order_number'], 'WO3-26-03715');
    // Split too: one part found by its zero form, the other by its plain form.
    final (s2, _, hub2, pk2) = await setup([
      {'id': 'wo-z', 'project_id': 'pr-z', 'wo_number': 'W03-26-03715'},
      _b,
    ], ['WO3-26-03715', 'W03-26-03716']);
    expect((await s2.sendPickup(pk2, proj)).error, isNull);
    expect(byWo(hub2, 'WO3-26-03715')['work_order_id'], 'wo-z');
    expect(byWo(hub2, 'WO3-26-03716')['work_order_id'], 'wo-b');
  });

  test('no valid WO on any sample: stays unlinked as before', () async {
    final (s, _, hub, pk) = await setup([_a, _b], ['', 'Pending', '3715']);
    final r = await s.sendPickup(pk, proj);
    expect(r.error, isNull);
    expect(rows(hub).length, 1);
    expect(rows(hub).single['work_order_id'], isNull);
    expect(det(rows(hub).single)['test_key'], 'pickup-pk1');
    expect(ids(rows(hub).single), ['s0', 's1', 's2']);
    expect(s.sentPickups, contains('pk1'));
  });

  test('day typed with a real WO: nothing changes (the samples\' own WOs are not used)', () async {
    final (s, _, hub, pk) = await setup([_a, _b], ['WO3-26-03715', 'WO3-26-03716'], dayWo: 'WO3-26-03716');
    expect((await s.sendPickup(pk, proj)).error, isNull);
    expect(rows(hub).length, 1);
    expect(rows(hub).single['work_order_id'], 'wo-b');
    expect(ids(rows(hub).single), ['s0', 's1']);
  });

  test('a test with no WO yet and several WOs on the pickup: it goes out unlinked on its own, blank lines are left out', () async {
    final (s, d, hub, pk) = await setup([_a, _b], ['WO3-26-03715', 'WO3-26-03716', '']);
    pk.samples.add(pm.Sample(id: 'blank'));
    expect((await s.sendPickup(pk, proj)).error, isNull);
    expect(rows(hub).length, 3);
    final none = rows(hub).firstWhere((r) => r['work_order_id'] == null);
    expect(ids(none), ['s2']);
    expect(det(none)['test_key'], 'pickup-pk1');
    expect(d.samples.length, 3);
  });

  test('a pickup sent whole and later split replaces the old row; deleting it removes every part', () async {
    final (s, _, hub, pk) = await setup([_a, _b], ['WO3-26-03715', 'WO3-26-03715']);
    await s.sendPickup(pk, proj);
    expect(rows(hub).length, 1);
    // One test changes WO and the pickup is sent again: now two parts, and the old whole row is gone.
    final test2 = s.projects.single.days.single.samples.last;
    test2.woNumber = 'WO3-26-03716';
    await s.sendPickup(pk, proj);
    expect(rows(hub).length, 2);
    expect(rows(hub).map((r) => det(r)['test_key']), isNot(contains('pickup-pk1')));
    // Back to one WO: the parts are replaced by the whole row.
    test2.woNumber = 'WO3-26-03715';
    await s.sendPickup(pk, proj);
    expect(rows(hub).length, 1);
    expect(det(rows(hub).single)['test_key'], 'pickup-pk1');
    // Split again, then delete the pickup: nothing is left in the hub.
    test2.woNumber = 'WO3-26-03716';
    await s.sendPickup(pk, proj);
    expect(rows(hub).length, 2);
    await s.deletePickupFromHub('pk1');
    expect(rows(hub), isEmpty);
    expect(s.pickupKeys, isEmpty);
  });
}
