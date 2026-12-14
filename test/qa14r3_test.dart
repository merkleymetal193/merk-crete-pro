// ignore_for_file: avoid_print, curly_braces_in_flow_control_structures

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/hooks.dart';
import 'package:merk_field/pickup/models.dart' as pm;
import 'package:merk_field/pickup/store.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/test_info.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support.dart';

class TraceHub extends FakeHub {
  bool refuseDeletes = false;
  int offAfterUps = -1;
  int maxDup = 0;
  final seq = <String>[];
  final violations = <String>[];
  String where = '';
  void _chk() {
    for (final type in ['concrete_sample', 'concrete_sample_review']) {
      final ids = <String, int>{};
      for (final e in rows.entries) {
        if (!e.key.startsWith('$type|')) continue;
        final id = e.value.sampleId ?? '(none)';
        ids[id] = (ids[id] ?? 0) + 1;
      }
      for (final en in ids.entries) {
        if (en.value > maxDup) maxDup = en.value;
        if (en.value > 1) violations.add('$where $type dup ${en.key} x${en.value}');
      }
    }
    for (final e in rows.entries) {
      if (!e.key.startsWith('pickup_request|')) continue;
      final ids = [for (final x in (e.value.details['samples'] as List? ?? const [])) '${(x as Map)['setId']}'];
      if (ids.toSet().length != ids.length) violations.add('$where pickup dup $ids');
    }
  }
  @override
  Future<void> upsert(HubTarget target, HubRecord record) async {
    await super.upsert(target, record);
    if (record.recordType == 'concrete_sample') seq.add('up ${record.sampleId}');
    _chk();
    if (record.recordType == 'concrete_sample_review' && offAfterUps > 0 && --offAfterUps == 0) online = false;
  }
  @override
  Future<void> deleteRows(List<String> keys) async {
    if (refuseDeletes && online && loggedIn) throw Exception('403 permission denied for table tests');
    await super.deleteRows(keys);
    seq.add('del');
    _chk();
  }
}

String rowsDesc(FakeHub h) => (h.rows.entries.where((e) => e.key.startsWith('concrete_sample|')).map((e) => e.value.sampleId).toList()..sort()).toString();
int reviews(FakeHub h) => h.count('concrete_sample_review');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => pickupHooks.store = null);

  Future<(FieldStore, TraceHub, FieldDay, List<FieldSample>, pm.Pickup, Directory)> mk({int n = 3, List<int> sent = const [0, 1, 2]}) async {
    final hub = TraceHub();
    final docs = Directory.systemTemp.createTempSync('q14');
    final store = testStore(hub: hub, docs: docs);
    final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
    final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
    final s = <FieldSample>[];
    for (var i = 0; i < n; i++) { final x = await store.addSample(d); x.truck = '1$i'; x.times[TruckTime.cast] = DateTime(2026, 11, 28, 6); s.add(x); }
    for (final i in sent) { expect((await store.sendSample(s[i])).error, isNull); }
    final proj = pm.Project(id: 'pp1', name: 'Harbor Blvd Bridge', number: '260412.1');
    final pickup = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'Pickup 1', jobSite: 'x', workOrder: '', date: d.date, dayId: d.id,
      samples: [for (final i in sent) pm.Sample(id: 'ps-$i', mixId: 'm', sets: 1, perSet: 4, castAt: DateTime(2026, 11, 28, 6), testId: s[i].id, setId: effectiveInfo(s[i], 'field_sample_id', day: d))]);
    pickupHooks.store = PickupStore()..projects = [proj]..pickups = [pickup];
    expect((await store.sendPickup(pickup, proj)).error, isNull);
    await store.retryOutbox();
    hub.seq.clear(); hub.maxDup = 0;
    return (store, hub, d, s, pickup, docs);
  }

  test('Q2 delete-for-good offline (sent C02 of 3), then online retry', () async {
    final (store, hub, d, s, pk, _) = await mk();
    hub.online = false;
    await store.deleteSample(d, s[1]);
    print('Q2 outbox order: ${store.outbox.map((o) => '${o.kind}:${o.lastError}').toList()}');
    hub.online = true;
    final ins = hub.inserts;
    await store.retryOutbox();
    print('Q2 seq=${hub.seq} maxDupFieldIdDuringFlush=${hub.maxDup} final=${rowsDesc(hub)} reviews=${reviews(hub)} newInserts=${hub.inserts - ins} outbox=${store.outbox.length}');
  });

  test('Q3 delete-for-good offline then delete refused (403) on retry', () async {
    final (store, hub, d, s, pk, _) = await mk();
    hub.online = false;
    await store.deleteSample(d, s[1]);
    hub.online = true; hub.refuseDeletes = true;
    await store.retryOutbox();
    print('Q3 seq=${hub.seq} maxDup=${hub.maxDup} final=${rowsDesc(hub)} outbox=${store.outbox.map((o) => '${o.kind}:${o.lastError}').toList()}');
  });

  test('Q4 move-to-RD offline (sent C02), delete refused on retry', () async {
    final (store, hub, d, s, pk, _) = await mk();
    hub.online = false;
    await store.moveSampleToRecentlyDeleted(d, s[1]);
    print('Q4 outbox order: ${store.outbox.map((o) => '${o.kind}:${o.lastError}').toList()}');
    hub.online = true; hub.refuseDeletes = true;
    await store.retryOutbox();
    print('Q4 seq=${hub.seq} maxDup=${hub.maxDup} final=${rowsDesc(hub)} outbox=${store.outbox.map((o) => '${o.kind}:${o.lastError}').toList()}');
  });

  test('Q4b move-to-RD offline, plain online retry', () async {
    final (store, hub, d, s, pk, _) = await mk();
    hub.online = false;
    await store.moveSampleToRecentlyDeleted(d, s[1]);
    hub.online = true;
    await store.retryOutbox();
    print('Q4b seq=${hub.seq} maxDup=${hub.maxDup} final=${rowsDesc(hub)} reviews=${reviews(hub)} outbox=${store.outbox.length}');
  });

  test('Q5 restart with queue pending (delete-for-good offline)', () async {
    final (store, hub, d, s, pk, docs) = await mk();
    hub.online = false;
    await store.deleteSample(d, s[1]);
    await store.save();
    final store2 = testStore(hub: hub, docs: docs);
    await store2.load();
    print('Q5 reloaded outbox: ${store2.outbox.map((o) => '${o.kind}:${o.lastError}').toList()} numbers=${store2.projects.first.days.first.samples.map((x) => x.number).toList()}');
    hub.online = true;
    final ins = hub.inserts;
    await store2.retryOutbox();
    print('Q5 seq=${hub.seq} maxDup=${hub.maxDup} final=${rowsDesc(hub)} newInserts=${hub.inserts - ins} outbox=${store2.outbox.length}');
  });

  test('Q6 move-to-RD offline then restore before flush', () async {
    final (store, hub, d, s, pk, _) = await mk();
    hub.online = false;
    await store.moveSampleToRecentlyDeleted(d, s[1]);
    await store.restoreSample(d, s[1]);
    print('Q6 numbers=${d.samples.map((x) => '${x.number}').toList()} restored=${s[1].number} outbox=${store.outbox.map((o) => '${o.kind}:${o.lastError}').toList()}');
    hub.online = true;
    final ins = hub.inserts;
    await store.retryOutbox();
    print('Q6 seq=${hub.seq} maxDup=${hub.maxDup} final=${rowsDesc(hub)} reviews=${reviews(hub)} newInserts=${hub.inserts - ins} pickupSetIds=${pk.samples.map((x) => x.setId).toList()}');
  });

  test('Q7 repeated deletes offline (C02 then new C02) then online', () async {
    final (store, hub, d, s, pk, _) = await mk(n: 4, sent: [0, 1, 2, 3]);
    hub.online = false;
    await store.deleteSample(d, s[1]);
    await store.moveSampleToRecentlyDeleted(d, s[2]);
    print('Q7 numbers=${d.samples.map((x) => x.number).toList()} outbox=${store.outbox.map((o) => '${o.kind}:${o.lastError}').toList()}');
    hub.online = true;
    await store.retryOutbox();
    print('Q7 seq=${hub.seq} maxDup=${hub.maxDup} final=${rowsDesc(hub)} reviews=${reviews(hub)} pickup=${pk.samples.map((x) => x.setId).toList()} hubPickup=${[for (final x in hub.rows['pickup_request|pickup-pk1']!.details['samples'] as List) (x as Map)['setId']]}');
  });

  test('Q8 online delete-for-good sent C02: order & final', () async {
    final (store, hub, d, s, pk, _) = await mk();
    await store.deleteSample(d, s[1]);
    await store.retryOutbox();
    print('Q8 seq=${hub.seq} maxDup=${hub.maxDup} final=${rowsDesc(hub)} reviews=${reviews(hub)}');
  });

  test('Q9 restore collision: move C02 to RD, new sample, restore', () async {
    final (store, hub, d, s, pk, _) = await mk();
    await store.moveSampleToRecentlyDeleted(d, s[1]);
    await store.retryOutbox();
    final nw = await store.addSample(d); nw.truck = '99'; nw.times[TruckTime.cast] = DateTime(2026, 11, 28, 7);
    await store.sendSample(nw);
    await store.restoreSample(d, s[1]);
    await store.retryOutbox();
    print('Q9 numbers=${d.samples.map((x) => '${x.number}').toList()} restored=${s[1].number} new=${nw.number} maxDup=${hub.maxDup} final=${rowsDesc(hub)} reviews=${reviews(hub)} nextNew=${d.nextSampleNumber}');
  });

  test('Q10 delete-for-good offline + new sample sent before flush', () async {
    final (store, hub, d, s, pk, _) = await mk();
    hub.online = false;
    await store.deleteSample(d, s[2]); // last sample, no renumber
    hub.online = true;
    final nw = await store.addSample(d); nw.truck = '99'; nw.times[TruckTime.cast] = DateTime(2026, 11, 28, 7);
    await store.sendSample(nw);
    print('Q10 new=${nw.number} before retry final=${rowsDesc(hub)} maxDup=${hub.maxDup}');
    await store.retryOutbox();
    print('Q10 after retry final=${rowsDesc(hub)}');
  });

  test('Q13 restore puts sample back on pickup; email order', () async {
    final (store, hub, d, s, pk, _) = await mk();
    await store.moveSampleToRecentlyDeleted(d, s[1]);
    await store.retryOutbox();
    final mid = [for (final x in hub.rows['pickup_request|pickup-pk1']!.details['samples'] as List) (x as Map)['setId']];
    await store.restoreSample(d, s[1]);
    await store.retryOutbox();
    final hp = [for (final x in hub.rows['pickup_request|pickup-pk1']!.details['samples'] as List) (x as Map)['setId']];
    print('Q13 afterMove hubPickup=$mid afterRestore phone=${pk.samples.map((x) => x.setId).toList()} hub=$hp nums=${d.samples.map((x) => x.number).toList()} restored=${s[1].number} viol=${hub.violations.length}');
  });

  for (final rd in [false, true]) {
    test('R1 online delete (rd=$rd), then New Sample + Send before any retry', () async {
      final (store, hub, d, s, pk, _) = await mk();
      await store.retryOutbox();
      if (rd) { await store.moveSampleToRecentlyDeleted(d, s[0]); } else { await store.deleteSample(d, s[0]); }
      final ob = store.outbox.map((o) => '${o.kind}:${o.lastError}').toList();
      final x = await store.addSample(d); x.truck = '99'; x.times[TruckTime.cast] = DateTime(2026, 11, 28, 6);
      final r = await store.sendSample(x);
      print('R1 rd=$rd outboxAfterDelete=$ob new#=${x.number} sendErr=${r.error?.message} hubAfterSend=${rowsDesc(hub)} viol=${hub.violations}');
      await store.retryOutbox();
      print('R1 rd=$rd afterRetry=${rowsDesc(hub)}');
    });
  }
  test('R2 offline: queued unsent New Sample, then delete #1 offline, then online flush', () async {
    final (store, hub, d, s, pk, _) = await mk();
    hub.online = false;
    final x = await store.addSample(d); x.truck = '99'; x.times[TruckTime.cast] = DateTime(2026, 11, 28, 6);
    await store.sendSample(x);
    await store.deleteSample(d, s[0]);
    print('R2 outbox=${store.outbox.map((o) => '${o.kind}:${o.id == x.id ? 'NEW' : o.id}').toList()} nums=${d.samples.map((e) => e.number).toList()}');
    hub.online = true;
    await store.retryOutbox();
    print('R2 seq=${hub.seq} viol=${hub.violations} final=${rowsDesc(hub)}');
  });
  test('R3 online: sendDay right after delete', () async {
    final (store, hub, d, s, pk, _) = await mk();
    await store.deleteSample(d, s[0]);
    await store.sendDay(d);
    print('R3 seq=${hub.seq} viol=${hub.violations} final=${rowsDesc(hub)}');
  });

  test('R4 offline edit+send #2, offline delete #1, online flush', () async {
    final (store, hub, d, s, pk, _) = await mk(n: 4, sent: const [0, 1, 2, 3]);
    hub.online = false;
    s[1].truck = '77'; await store.changed();
    await store.sendSample(s[1]);
    await store.deleteSample(d, s[0]);
    print('R4 outbox=${store.outbox.map((o) => '${o.kind}:${o.lastError}').toList()}');
    hub.online = true;
    await store.retryOutbox();
    print('R4 seq=${hub.seq} viol=${hub.violations.toSet()} final=${rowsDesc(hub)}');
  });

  test('R4b same, signal drops right after the first resend', () async {
    final (store, hub, d, s, pk, _) = await mk(n: 4, sent: const [0, 1, 2, 3]);
    hub.online = false;
    s[1].truck = '77'; await store.changed();
    await store.sendSample(s[1]);
    await store.deleteSample(d, s[0]);
    hub.online = true; hub.offAfterUps = 1;
    await store.retryOutbox();
    print('R4b afterDrop hub=${rowsDesc(hub)} outbox=${store.outbox.map((o) => '${o.kind}:${o.lastError}').toList()} banner=${store.dayDeleteRefused(d)}');
  });

  test('S1 split pickup (two WOs on an unlinked day): delete + restore', () async {
    final hub = TraceHub();
    final store = testStore(hub: hub, docs: Directory.systemTemp.createTempSync('q14s'));
    final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
    final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: '');
    final s = <FieldSample>[];
    for (var i = 0; i < 4; i++) { final x = await store.addSample(d); x.truck = '1$i'; x.woNumber = i < 2 ? 'WO1-26-31540' : 'WO1-26-31541'; x.times[TruckTime.cast] = DateTime(2026, 11, 28, 6); s.add(x); }
    for (final x in s) { await store.sendSample(x); }
    final proj = pm.Project(id: 'pp1', name: 'Harbor Blvd Bridge', number: '260412.1');
    final pickup = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'Pickup 1', jobSite: 'x', workOrder: '', date: d.date, dayId: d.id,
      samples: [for (var i = 0; i < 4; i++) pm.Sample(id: 'ps-$i', mixId: 'm', sets: 1, perSet: 4, castAt: DateTime(2026, 11, 28, 6), testId: s[i].id, setId: effectiveInfo(s[i], 'field_sample_id', day: d))]);
    pickupHooks.store = PickupStore()..projects = [proj]..pickups = [pickup];
    await store.sendPickup(pickup, proj); await store.retryOutbox();
    String pk() => [for (final e in hub.rows.entries) if (e.key.startsWith('pickup_request|')) '${e.key.split('|')[1]}:${[for (final x in e.value.details['samples'] as List) (x as Map)['setId']]}'].join(' ');
    print('S1 before ${pk()} master=${rowsDesc(hub)}');
    await store.moveSampleToRecentlyDeleted(d, s[0]); await store.retryOutbox();
    print('S1 afterRD(s0) ${pk()} master=${rowsDesc(hub)} phone=${pickup.samples.map((x) => x.setId).toList()}');
    await store.restoreSample(d, s[0]); await store.retryOutbox();
    print('S1 afterRestore ${pk()} master=${rowsDesc(hub)} phone=${pickup.samples.map((x) => x.setId).toList()} s0#=${s[0].number}');
    await store.deleteSample(d, s[2]); await store.retryOutbox();
    print('S1 afterDelForGood(s2) ${pk()} master=${rowsDesc(hub)} viol=${hub.violations.toSet()} outbox=${store.outbox.length}');
  });
  test('H1 refused delete on day A does not hold day B; releases on success', () async {
    final (store, hub, d, s, pk, _) = await mk();
    final dB = await store.addDay(store.projects.first, date: DateTime(2026, 11, 29), woNumber: 'WO1-26-31599');
    final b = await store.addSample(dB); b.truck = '55'; b.times[TruckTime.cast] = DateTime(2026, 11, 29, 6);
    hub.refuseDeletes = true;
    await store.moveSampleToRecentlyDeleted(d, s[0]);
    final rB = await store.sendSample(b);
    final x = await store.addSample(d); x.truck = '99'; x.times[TruckTime.cast] = DateTime(2026, 11, 28, 6);
    final rA = await store.sendSample(x);
    final rDay = await store.sendDay(d);
    for (var i = 0; i < 3; i++) { for (final o in store.outbox) { o.lastAttemptAt = null; } await store.retryOutbox(); }
    print('H1 dayB err=${rB.error?.message} dayA new err=${rA.error?.message} sendDay err=${rDay.error?.message} heldA=${store.dayHeldForDelete(d)} heldB=${store.dayHeldForDelete(dB)} outbox=${store.outbox.map((o) => '${o.kind}:${o.lastError}').toList()} hub=${rowsDesc(hub)}');
    hub.refuseDeletes = false;
    for (final o in store.outbox) { o.lastAttemptAt = null; }
    await store.retryOutbox();
    print('H1 released heldA=${store.dayHeldForDelete(d)} outbox=${store.outbox.length} hub=${rowsDesc(hub)} viol=${hub.violations.toSet()}');
  });
}
