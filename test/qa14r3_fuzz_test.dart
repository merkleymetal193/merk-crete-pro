// ignore_for_file: avoid_print, curly_braces_in_flow_control_structures

import 'dart:io';
import 'dart:math';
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
  final violations = <String>[];
  String where = '';
  int nW = 0;
  void _chk() {
    nW++;
    for (final type in ['concrete_sample', 'concrete_sample_review']) {
      final ids = <String, int>{};
      for (final e in rows.entries) {
        if (!e.key.startsWith('$type|')) continue;
        final id = e.value.sampleId ?? '(none)';
        ids[id] = (ids[id] ?? 0) + 1;
      }
      for (final en in ids.entries) {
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
  Future<void> upsert(HubTarget target, HubRecord record) async { await super.upsert(target, record); _chk(); }
  @override
  Future<void> deleteRows(List<String> keys) async {
    if (refuseDeletes && online && loggedIn) throw Exception('403 permission denied for table tests');
    await super.deleteRows(keys); _chk();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => pickupHooks.store = null);

  for (final flush in [false, true]) test('FUZZ flush=$flush', () async {
    var totalViol = 0, totalOps = 0, totalWrites = 0, nonConverged = 0;
    final firstViol = <String>[];
    for (var seed = 1; seed <= 300; seed++) {
      final rnd = Random(seed);
      final hub = TraceHub();
      final docs = Directory.systemTemp.createTempSync('fz');
      var store = testStore(hub: hub, docs: docs);
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d0 = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final proj = pm.Project(id: 'pp1', name: 'Harbor Blvd Bridge', number: '260412.1');
      final pstore = PickupStore()..projects = [proj]..pickups = [];
      pickupHooks.store = pstore;
      void wire(FieldStore st) { st.pickupLookup = (id) { final x = pstore.pickupById(id); return x == null ? null : (x, proj); }; }
      wire(store);
      FieldDay day() => store.projects.first.days.firstWhere((x) => x.id == d0.id);
      Future<FieldSample> add() async { final x = await store.addSample(day()); x.truck = '${rnd.nextInt(90) + 10}'; x.times[TruckTime.cast] = DateTime(2026, 11, 28, 6); await store.changed(); return x; }
      for (var i = 0; i < 3 + rnd.nextInt(3); i++) { await add(); }
      await store.sendDay(day());
      var pkN = 0;
      Future<void> mkPickup() async {
        final d = day();
        if (d.samples.isEmpty) return;
        final pick = d.samples.where((_) => rnd.nextBool()).toList();
        if (pick.isEmpty) pick.add(d.samples.first);
        final pu = pm.Pickup(id: 'pk${pkN++}', projectId: 'pp1', title: 'P', jobSite: 'x', workOrder: '', date: d.date, dayId: d.id,
          samples: [for (final s in pick) pm.Sample(id: 'ps-${s.id}-$pkN', mixId: 'm', sets: 1, perSet: 4, castAt: DateTime(2026, 11, 28, 6), testId: s.id, setId: effectiveInfo(s, 'field_sample_id', day: d))]);
        pstore.pickups.add(pu);
        await store.sendPickup(pu, proj);
      }
      await mkPickup();
      final log = <String>[];
      for (var step = 0; step < 25; step++) {
        final d = day();
        final op = rnd.nextInt(11);
        hub.where = 'seed$seed step$step';
        String name = '';
        try {
          switch (op) {
            case 0: if (d.samples.isNotEmpty) { final s = d.samples[rnd.nextInt(d.samples.length)]; name = 'del#${s.number}'; await store.deleteSample(d, s); } break;
            case 1: if (d.samples.isNotEmpty) { final s = d.samples[rnd.nextInt(d.samples.length)]; name = 'rd#${s.number}'; await store.moveSampleToRecentlyDeleted(d, s); } break;
            case 2: if (d.deletedSamples.isNotEmpty) { final s = d.deletedSamples[rnd.nextInt(d.deletedSamples.length)]; name = 'restore'; await store.restoreSample(d, s); } break;
            case 3: name = 'new+send'; final x = await add(); await store.sendSample(x); break;
            case 4: name = 'offline'; hub.online = false; break;
            case 5: name = 'online'; hub.online = true; break;
            case 6: name = 'refuse${hub.refuseDeletes ? 'Off' : 'On'}'; hub.refuseDeletes = !hub.refuseDeletes; break;
            case 7: name = 'retry'; for (final o in store.outbox) { o.lastAttemptAt = null; } await store.retryOutbox(); break;
            case 8: name = 'restart'; await store.save(); store = testStore(hub: hub, docs: docs); await store.load(); wire(store); break;
            case 9: name = 'sendDay'; await store.sendDay(d); break;
            case 10: name = 'pickup'; await mkPickup(); break;
          }
        } catch (e) { name = '$name EXC $e'; }
        if (flush && (op <= 2)) { hub.where = 'seed$seed step$step-flush'; for (final o in store.outbox) { o.lastAttemptAt = null; } await store.retryOutbox(); }
        log.add(name);
        totalOps++;
      }
      // converge
      hub.online = true; hub.refuseDeletes = false; hub.where = 'seed$seed final';
      for (var k = 0; k < 4; k++) { for (final o in store.outbox) { o.lastAttemptAt = null; } await store.retryOutbox(); }
      final d = day();
      final live = {for (final s in d.samples) if (s.sentAt != null) s.id: effectiveInfo(s, 'field_sample_id', day: d)};
      final hubIds = {for (final e in hub.rows.entries) if (e.key.startsWith('concrete_sample|')) e.key.split('|')[1]: e.value.sampleId};
      final rdIds = d.deletedSamples.map((s) => s.id).toSet();
      var bad = false;
      for (final en in hubIds.entries) { if (rdIds.contains(en.key) || (live.containsKey(en.key) && live[en.key] != en.value) || (!live.containsKey(en.key))) bad = true; }
      for (final en in live.entries) { if (hubIds[en.key] != en.value) bad = true; }
      final nums = d.samples.map((x) => x.number).toList();
      final contiguous = nums.length == nums.toSet().length && (nums.isEmpty || (nums.reduce(max) == nums.length));
      if (bad || !contiguous || store.outbox.isNotEmpty) { nonConverged++; if (nonConverged <= 3) print('NONCONV seed$seed contiguous=$contiguous nums=$nums outbox=${store.outbox.map((o) => '${o.kind}:${o.lastError}').toList()} hub=$hubIds live=$live ops=$log'); }
      if (hub.violations.isNotEmpty) { totalViol += hub.violations.length; if (firstViol.length < 6) firstViol.add('${hub.violations.first} ops=$log'); }
      totalWrites += hub.nW;
      pickupHooks.store = null;
    }
    print('FUZZ flush=$flush seeds=300 ops=$totalOps hubWrites=$totalWrites violations=$totalViol nonConverged=$nonConverged');
    for (final v in firstViol) { print('FUZZVIOL flush=$flush $v'); }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
