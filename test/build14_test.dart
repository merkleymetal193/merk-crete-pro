// 1.0.0+14: Fix 1 a delete closes the gap (later samples drop by one, sent
// ones re-send to their same hub rows), Fix 2 a pickup from a day linked to a
// Master record carries that record's project_id and work_order_id. Fake hub only.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/hooks.dart';
import 'package:merk_field/pickup/models.dart' as pm;
import 'package:merk_field/pickup/report.dart' as pkr;
import 'package:merk_field/pickup/store.dart';
import 'package:merk_field/screens/day_screen.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

/// Fake hub that resolves like the real one for linking: a Master record id
/// gives that record's project and work order; a WO not in Master and no
/// link gives an unlinked target when a WO is not required (pickups).
class LinkHub extends FakeHub {
  static const projectId = 'f38e87bc-d881-4d16-8782-09e7024eedfe';
  static const woId = '642671e4-aa69-445b-8020-74a7f1d56d93';
  final targets = <String, HubTarget>{};

  /// true (the real rule): a real WO typed but not in Master holds the send.
  bool holdTypedWo = true;

  @override
  Future<HubTarget> resolve({String? workOrderId, String woNumber = '', bool requireWorkOrder = true}) async {
    if (!loggedIn) throw const SendError(SendFail.signIn);
    if (!online) throw const SocketException('Failed host lookup: hub');
    if (workOrderId == woId) return const HubTarget(companyId: 'co', userId: 'me', projectId: projectId, workOrderId: woId);
    if (requireWorkOrder || (holdTypedWo && isValidWo(woNumber))) throw const SendError(SendFail.noWorkOrder);
    return const HubTarget(companyId: 'co', userId: 'me');
  }

  @override
  Future<void> upsert(HubTarget target, HubRecord record) async {
    await super.upsert(target, record);
    targets[record.testKey] = target;
  }
}

/// r3: records every hub write and the most concrete_sample rows that ever
/// shared one field sample ID at the same time; can refuse deletes (403).
class DupHub extends FakeHub {
  final ops = <String>[];
  int maxDup = 0;
  bool refuseDeletes = false;
  // r4: the signal drops after this many Review rows are written.
  int offAfterUps = -1;
  // r4: the hub refuses sample rows (403) while set.
  bool refuseUps = false;

  void _check() {
    final seen = <String, int>{};
    for (final r in rows.values.where((r) => r.recordType == 'concrete_sample')) {
      final k = r.sampleId ?? '';
      if (k.isEmpty) continue;
      seen[k] = (seen[k] ?? 0) + 1;
    }
    for (final v in seen.values) {
      if (v > maxDup) maxDup = v;
    }
  }

  @override
  Future<void> upsert(HubTarget target, HubRecord record) async {
    if (refuseUps && online && record.recordType == 'concrete_sample') throw Exception('status 403 permission denied');
    await super.upsert(target, record);
    ops.add('upsert:${record.recordType}|${record.testKey}');
    _check();
    if (record.recordType == 'concrete_sample_review' && offAfterUps > 0 && --offAfterUps == 0) online = false;
  }

  @override
  Future<void> deleteRows(List<String> testKeys) async {
    if (refuseDeletes && online && loggedIn) throw Exception('status 403 permission denied');
    await super.deleteRows(testKeys);
    ops.add('delete:${testKeys.first}');
    _check();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => pickupHooks.store = null);

  pm.Pickup pickupFor(FieldDay d, List<FieldSample> tests, {String id = 'pk1', String workOrder = ''}) => pm.Pickup(
        id: id,
        projectId: 'pp1',
        title: 'Pickup 1',
        jobSite: 'Harbor Blvd Bridge',
        workOrder: workOrder,
        date: d.date,
        dayId: d.id,
        samples: [
          for (final s in tests)
            pm.Sample(id: 'ps-${s.id}', mixId: '4SP3410A', sets: 1, perSet: 4, castAt: DateTime(2026, 11, 28, 6), testId: s.id, setId: effectiveInfo(s, 'field_sample_id', day: d)),
        ],
      );

  group('Fix 1: a delete closes the gap', () {
    Future<(FieldStore, FakeHub, FieldDay, List<FieldSample>, pm.Pickup)> realCase() async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final s = [await store.addSample(d), await store.addSample(d), await store.addSample(d)];
      for (final x in s) {
        x.truck = '1${x.number}';
        x.times[TruckTime.cast] = DateTime(2026, 11, 28, 6);
      }
      expect((await store.sendSample(s[0])).error, isNull);
      expect((await store.sendSample(s[2])).error, isNull);
      final proj = pm.Project(id: 'pp1', name: 'Harbor Blvd Bridge', number: '260412.1');
      final pickup = pickupFor(d, [s[0], s[2]]);
      pickupHooks.store = PickupStore()
        ..projects = [proj]
        ..pickups = [pickup];
      expect((await store.sendPickup(pickup, proj)).error, isNull);
      await store.retryOutbox();
      expect(store.outbox, isEmpty);
      return (store, hub, d, s, pickup);
    }

    Future<void> checkRealCase(FieldStore store, FakeHub hub, FieldDay d, List<FieldSample> s, pm.Pickup pickup) async {
      expect([for (final x in d.samples) x.number], [1, 2], reason: 'sample 3 became 2');
      expect(s[2].number, 2);
      expect(s[0].number, 1);
      // r4: online, the resends go right after the delete (not on the timer).
      expect(store.outbox, isEmpty, reason: 'the renumbered sample and the sent pickup already went again');
      expect(pickup.samples.map((x) => x.setId), ['1', '2'], reason: 'the pickup shows the new number'); // +22 (Chris OK, Dec 23): plain sample number
      final inserts = hub.inserts;
      await store.retryOutbox();
      expect(store.outbox, isEmpty);
      expect(hub.inserts, inserts, reason: 'same hub rows updated, nothing new');
      expect(hub.count('concrete_sample'), 2);
      expect(hub.count('concrete_sample_review'), 2);
      expect(hub.count('pickup_request'), 1);
      final full = hub.rows['concrete_sample|${s[2].id}']!;
      expect((full.details['sample'] as Map)['number'], 2);
      expect((full.details['sample'] as Map)['name'], 'Sample 2');
      expect((full.details['sample'] as Map)['field_sample_id'], '2'); // +22 (Chris OK, Dec 23): plain sample number
      expect(full.details['report_text'], contains('Sample 2'));
      expect(full.details['report_text'], isNot(contains('Sample 3')));
      expect(full.sampleId, '2'); // +22 (Chris OK, Dec 23): plain sample number
      final review = hub.rows['concrete_sample_review|review-${s[2].id}']!;
      expect(review.details['sample'], 'Sample 2');
      final pk = hub.rows['pickup_request|pickup-${pickup.id}']!;
      expect([for (final x in pk.details['samples'] as List) (x as Map)['setId']], ['1', '2']); // +22 (Chris OK, Dec 23): plain sample number
      final next = await store.addSample(d);
      expect(next.number, 3, reason: 'next New Sample is max + 1');
      expect(d.lastSampleNumber, 3);
    }

    test('real case, delete for good: 1, 2, 3 with 1 and 3 sent and on a sent pickup; delete 2', () async {
      final (store, hub, d, s, pickup) = await realCase();
      await store.deleteSample(d, s[1]);
      await checkRealCase(store, hub, d, s, pickup);
    });

    test('real case, moved to Recently Deleted: the same', () async {
      final (store, hub, d, s, pickup) = await realCase();
      await store.moveSampleToRecentlyDeleted(d, s[1]);
      expect(d.deletedSamples, [s[1]]);
      await checkRealCase(store, hub, d, s, pickup);
    });

    test('a deleted sample that was sent still has its hub rows deleted; later ones drop by one', () async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final s = [for (var i = 0; i < 4; i++) await store.addSample(d)];
      for (final x in s) {
        x.truck = '${x.number}';
        await store.sendSample(x);
      }
      await store.deleteSample(d, s[1]);
      expect(hub.deletes, containsAll([s[1].id, 'review-${s[1].id}']));
      expect([s[0].number, s[2].number, s[3].number], [1, 2, 3]);
      await store.retryOutbox();
      expect(hub.count('concrete_sample'), 3);
      expect((hub.rows['concrete_sample|${s[3].id}']!.details['sample'] as Map)['number'], 3);
      expect((await store.addSample(d)).number, 4);
    });

    test('unsent later samples drop too, and are not sent by it', () async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final s = [for (var i = 0; i < 3; i++) await store.addSample(d)];
      await store.moveSampleToRecentlyDeleted(d, s[0]);
      expect([s[1].number, s[2].number], [1, 2]);
      expect(store.outbox, isEmpty);
      expect(hub.writes, isEmpty);
    });

    test('a permanent delete from Recently Deleted moves nothing again', () async {
      final store = testStore();
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final s = [for (var i = 0; i < 3; i++) await store.addSample(d)];
      await store.moveSampleToRecentlyDeleted(d, s[0]);
      await store.deleteSample(d, s[0]);
      expect([s[1].number, s[2].number], [1, 2]);
      expect((await store.addSample(d)).number, 3);
    });

    test('restore from Recently Deleted takes the lowest open number; nothing else moves', () async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final s = [for (var i = 0; i < 3; i++) await store.addSample(d)];
      s[1].truck = '22';
      await store.sendSample(s[1]);
      await store.moveSampleToRecentlyDeleted(d, s[1]);
      expect(s[2].number, 2);
      await store.restoreSample(d, s[1]);
      expect([s[0].number, s[2].number, s[1].number], [1, 2, 3]);
      expect(store.outbox.any((o) => o.kind == 'sample' && o.id == s[1].id), isTrue, reason: 'in Master: same rows, new number');
      await store.retryOutbox();
      expect(hub.count('concrete_sample'), 1);
      expect((hub.rows['concrete_sample|${s[1].id}']!.details['sample'] as Map)['number'], 3);
      expect((await store.addSample(d)).number, 4);
    });

    test('other days are not touched', () async {
      final store = testStore();
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d1 = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final d2 = await store.addDay(p, date: DateTime(2026, 11, 29), woNumber: 'WO1-26-31541');
      final a = [for (var i = 0; i < 2; i++) await store.addSample(d1)];
      final b = [for (var i = 0; i < 2; i++) await store.addSample(d2)];
      await store.deleteSample(d1, a[0]);
      expect(a[1].number, 1);
      expect([b[0].number, b[1].number], [1, 2]);
    });
  });

  group('Fix 2: a pickup from a day linked to a Master record carries its project and work order', () {
    test('real case (Dec 11): pickup sent before the day was linked goes again with project_id and work_order_id', () async {
      final hub = LinkHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'State Route 57-60', number: '230383.1');
      final d = await store.addDay(p, date: DateTime(2026, 12, 11));
      final s = [await store.addSample(d), await store.addSample(d)];
      for (final x in s) {
        x.truck = '19${x.number}';
        x.times[TruckTime.cast] = DateTime(2026, 12, 11, 23);
      }
      final proj = pm.Project(id: 'pp1', name: 'State Route 57-60', number: '230383.1');
      final pickup = pickupFor(d, s, workOrder: 'WO1-26-31678');
      pickupHooks.store = PickupStore()
        ..projects = [proj]
        ..pickups = [pickup];
      // Typed WO only on the pickup, not in Master, day not linked yet: it never blocks the send.
      expect((await store.sendPickup(pickup, proj)).error, isNull);
      expect(hub.targets['pickup-${pickup.id}']!.workOrderId, isNull);
      // The day is linked to the Master record (Pick from Master / auto-fill), then the samples go.
      await store.fillDayFromMaster(p, d, workOrderId: LinkHub.woId, woNumber: '121126-163', hubProjectId: LinkHub.projectId);
      expect((await store.sendDay(d)).error, isNull);
      expect(hub.targets[s[0].id]!.workOrderId, LinkHub.woId);
      expect(store.outbox.any((o) => o.kind == 'pickup' && o.id == pickup.id), isTrue);
      await store.retryOutbox();
      expect(store.outbox, isEmpty);
      final t = hub.targets['pickup-${pickup.id}']!;
      expect(t.projectId, LinkHub.projectId);
      expect(t.workOrderId, LinkHub.woId);
      expect(hub.count('pickup_request'), 1, reason: 'same row, no duplicate');
      // Nothing more to do: a later sample send does not queue it again.
      s[0].truck = '1963';
      await store.sendSample(s[0]);
      expect(store.outbox.where((o) => o.kind == 'pickup'), isEmpty);
    });

    test('day already linked, no typed WO: the first send carries the link', () async {
      final hub = LinkHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'State Route 57-60', number: '230383.1');
      final d = await store.addDay(p, date: DateTime(2026, 12, 11), workOrderId: LinkHub.woId);
      final s1 = await store.addSample(d);
      final proj = pm.Project(id: 'pp1', name: 'State Route 57-60', number: '230383.1');
      final pickup = pickupFor(d, [s1]);
      expect((await store.sendPickup(pickup, proj)).error, isNull);
      final t = hub.targets['pickup-${pickup.id}']!;
      expect(t.projectId, LinkHub.projectId);
      expect(t.workOrderId, LinkHub.woId);
      expect(store.pickupLinks[pickup.id], LinkHub.woId);
    });

    test('linked through the Project box (Pick from Master) also queues the sent pickup', () async {
      final hub = LinkHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'State Route 57-60');
      final d = await store.addDay(p, date: DateTime(2026, 12, 11));
      final s1 = await store.addSample(d);
      final proj = pm.Project(id: 'pp1', name: 'State Route 57-60');
      final pickup = pickupFor(d, [s1]);
      store.sentPickups.add(pickup.id);
      store.pickupJobs[pickup.id] = (pickup, proj);
      await store.enterProjectNumber(p, d, number: '230383.1', hubProjectId: LinkHub.projectId, workOrderId: LinkHub.woId);
      expect(store.outbox.any((o) => o.kind == 'pickup' && o.id == pickup.id), isTrue);
      await store.retryOutbox();
      expect(hub.targets['pickup-${pickup.id}']!.workOrderId, LinkHub.woId);
    });

    test('the record each pickup went with survives a restart', () async {
      final store = testStore(hub: LinkHub());
      store.pickupLinks['pk1'] = LinkHub.woId;
      await store.save();
      final back = testStore(hub: LinkHub());
      await back.load();
      expect(back.pickupLinks, {'pk1': LinkHub.woId});
    });
  });

  group('r2: any delete compacts the day to 1..n; moving a sent sample to Recently Deleted removes its hub rows', () {
    Future<(FieldStore, LinkHub, FieldDay, List<FieldSample>, pm.Pickup)> dec11() async {
      final hub = LinkHub()..holdTypedWo = false;
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'State Route 57-60', number: '230383.1');
      final d = await store.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final a = await store.addSample(d);
      final gone = await store.addSample(d);
      final c = await store.addSample(d);
      d.samples.remove(gone); // sample 2 was deleted under the old build: a gap
      final u = await store.addSample(d);
      u.number = 4; // today's unsent test sample
      d.lastSampleNumber = 4;
      for (final x in [a, c]) {
        x.truck = '19${x.number}';
        x.times[TruckTime.cast] = DateTime(2026, 12, 11, 23);
      }
      final proj = pm.Project(id: 'pp1', name: 'State Route 57-60', number: '230383.1');
      final pickup = pickupFor(d, [a, c]);
      pickupHooks.store = PickupStore()
        ..projects = [proj]
        ..pickups = [pickup];
      // The pickup went out before the day was linked (both ids null), as on Dec 11.
      expect((await store.sendPickup(pickup, proj)).error, isNull);
      expect(hub.targets['pickup-${pickup.id}']!.workOrderId, isNull);
      // The day is linked to the Master record; samples 1 and 3 go. The unsent 4 stays unsent.
      d.workOrderId = LinkHub.woId;
      hub.holdTypedWo = true;
      expect((await store.sendDay(d)).error, isNull);
      expect(u.sentAt, isNull);
      expect([for (final x in d.samples) x.number], [1, 3, 4]);
      return (store, hub, d, [a, c, u], pickup);
    }

    Future<void> checkDec11(FieldStore store, LinkHub hub, FieldDay d, List<FieldSample> s, pm.Pickup pickup) async {
      final (a, c, u) = (s[0], s[1], s[2]);
      expect([a.number, c.number], [1, 2], reason: 'the old 3 became 2');
      expect(d.samples.contains(u), isFalse);
      // r4: online, the resends go right after the delete (not on the timer).
      expect(store.outbox, isEmpty, reason: 'the renumbered 2 and the pickup already went again');
      final inserts = hub.inserts;
      await store.retryOutbox();
      expect(store.outbox, isEmpty);
      expect(hub.inserts, inserts, reason: 'same rows, no duplicates');
      expect(hub.count('concrete_sample'), 2);
      expect(hub.count('concrete_sample_review'), 2);
      expect(hub.count('pickup_request'), 1);
      final full = hub.rows['concrete_sample|${c.id}']!;
      expect((full.details['sample'] as Map)['number'], 2);
      expect(full.details['report_text'], contains('Sample 2'));
      expect(full.details['report_text'], isNot(contains('Sample 3')));
      expect(hub.rows['concrete_sample_review|review-${c.id}']!.details['sample'], 'Sample 2');
      expect(hub.targets[c.id]!.workOrderId, LinkHub.woId);
      final t = hub.targets['pickup-${pickup.id}']!;
      expect(t.projectId, LinkHub.projectId);
      expect(t.workOrderId, LinkHub.woId);
      final pk = hub.rows['pickup_request|pickup-${pickup.id}']!;
      expect([for (final x in pk.details['samples'] as List) (x as Map)['setId']], ['1', '2']); // +22 (Chris OK, Dec 23): plain sample number
      expect((await store.addSample(d)).number, 3, reason: 'next New Sample is 3');
    }

    test('Dec 11 case, 1 and 3 sent on a sent pickup plus an unsent 4: delete 4 (moved to Recently Deleted) -> 1 and 2', () async {
      final (store, hub, d, s, pickup) = await dec11();
      await store.moveSampleToRecentlyDeleted(d, s[2]);
      await checkDec11(store, hub, d, s, pickup);
    });

    test('Dec 11 case, delete 4 for good -> the same', () async {
      final (store, hub, d, s, pickup) = await dec11();
      await store.deleteSample(d, s[2]);
      await checkDec11(store, hub, d, s, pickup);
    });

    test('deleting from Recently Deleted also closes old gaps', () async {
      final store = testStore();
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final a = await store.addSample(d);
      final b = await store.addSample(d);
      final c = await store.addSample(d);
      final e = await store.addSample(d);
      await store.moveSampleToRecentlyDeleted(d, e);
      d.samples.remove(b); // old gap
      expect([a.number, c.number], [1, 3]);
      await store.deleteSample(d, e);
      expect([a.number, c.number], [1, 2]);
      expect((await store.addSample(d)).number, 3);
    });

    test('moving a sent sample to Recently Deleted removes its Master and Review rows; later ones take its number once', () async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final s = [for (var i = 0; i < 3; i++) await store.addSample(d)];
      for (final x in s) {
        x.truck = '${x.number}';
        await store.sendSample(x);
      }
      await store.moveSampleToRecentlyDeleted(d, s[1]);
      expect(hub.deletes, containsAll([s[1].id, 'review-${s[1].id}']));
      await store.retryOutbox();
      expect(hub.count('concrete_sample'), 2);
      expect([for (final k in hub.rows.values.where((r) => r.recordType == 'concrete_sample')) (k.details['sample'] as Map)['number']]..sort(), [1, 2], reason: 'no two rows with one number');
    });

    test('offline: the removal waits in the queue; restoring first (new number) keeps it first and sends again after', () async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final s = [for (var i = 0; i < 2; i++) await store.addSample(d)];
      for (final x in s) {
        x.truck = '${x.number}';
        await store.sendSample(x);
      }
      hub.online = false;
      await store.moveSampleToRecentlyDeleted(d, s[0]);
      expect(store.outbox.any((o) => o.kind == 'delete' && o.id == s[0].id), isTrue);
      expect(s[1].number, 1);
      await store.restoreSample(d, s[0]);
      // r3: it comes back under a new number, so the waiting delete stays first in line.
      expect(store.outbox.first.kind, 'delete');
      expect(s[0].number, 2);
      hub.online = true;
      await store.retryOutbox();
      expect(store.outbox, isEmpty);
      expect(hub.count('concrete_sample'), 2);
      expect([for (final k in hub.rows.values.where((r) => r.recordType == 'concrete_sample')) (k.details['sample'] as Map)['number']]..sort(), [1, 2]);
    });

    test('offline, never restored: the retry removes the rows', () async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final s1 = await store.addSample(d);
      s1.truck = '5';
      await store.sendSample(s1);
      hub.online = false;
      await store.moveSampleToRecentlyDeleted(d, s1);
      hub.online = true;
      await store.retryOutbox();
      expect(hub.count('concrete_sample'), 0);
      expect(hub.count('concrete_sample_review'), 0);
    });

    test('a never-sent sample moved to Recently Deleted makes no hub call', () async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final s1 = await store.addSample(d);
      await store.moveSampleToRecentlyDeleted(d, s1);
      expect(hub.deletes, isEmpty);
      expect(store.outbox, isEmpty);
    });

    test('restore sends it under its lowest open number to the same rows (never two rows with one number)', () async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final s = [for (var i = 0; i < 3; i++) await store.addSample(d)];
      for (final x in s) {
        x.truck = '${x.number}';
        await store.sendSample(x);
      }
      await store.moveSampleToRecentlyDeleted(d, s[0]);
      expect([s[1].number, s[2].number], [1, 2]);
      await store.restoreSample(d, s[0]);
      expect(s[0].number, 3);
      await store.retryOutbox();
      expect(hub.count('concrete_sample'), 3);
      expect([for (final k in hub.rows.values.where((r) => r.recordType == 'concrete_sample')) (k.details['sample'] as Map)['number']]..sort(), [1, 2, 3]);
      expect((hub.rows['concrete_sample|${s[0].id}']!.details['sample'] as Map)['number'], 3);
    });
  });

  group('r3: deletes go first and hold the day; a deleted sample leaves its pickup', () {
    Future<(FieldStore, DupHub, FieldDay, List<FieldSample>, pm.Pickup, pm.Project)> sentDay(int n, {DupHub? hub}) async {
      final h = hub ?? DupHub();
      final store = testStore(hub: h);
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final s = [for (var i = 0; i < n; i++) await store.addSample(d)];
      for (final x in s) {
        x.truck = '2${x.number}';
        x.times[TruckTime.cast] = DateTime(2026, 11, 28, 6);
        expect((await store.sendSample(x)).error, isNull);
      }
      final proj = pm.Project(id: 'pp1', name: 'Harbor Blvd Bridge', number: '260412.1');
      final pickup = pickupFor(d, s);
      pickupHooks.store = PickupStore()
        ..projects = [proj]
        ..pickups = [pickup];
      expect((await store.sendPickup(pickup, proj)).error, isNull);
      await store.retryOutbox();
      expect(store.outbox, isEmpty);
      h.ops.clear();
      return (store, h, d, s, pickup, proj);
    }

    List<String> hubPickupIds(FakeHub hub, pm.Pickup pickup) =>
        [for (final x in hub.rows['pickup_request|pickup-${pickup.id}']!.details['samples'] as List) '${(x as Map)['setId']}'];

    for (final permanent in [true, false]) {
      final how = permanent ? 'deleted for good' : 'moved to Recently Deleted';
      test('delete C02 from a sent C01-C03 pickup ($how) -> [C01, C02], never two rows with one field ID', () async {
        final (store, hub, d, s, pickup, _) = await sentDay(3);
        if (permanent) {
          await store.deleteSample(d, s[1]);
        } else {
          await store.moveSampleToRecentlyDeleted(d, s[1]);
        }
        await store.retryOutbox();
        expect(store.outbox, isEmpty);
        expect(pickup.samples.map((x) => x.setId), ['1', '2']); // +22 (Chris OK, Dec 23): plain sample number
        expect(pickup.samples.map((x) => x.testId), [s[0].id, s[2].id]);
        expect(hubPickupIds(hub, pickup), ['1', '2']); // +22 (Chris OK, Dec 23): plain sample number
        expect(hub.count('pickup_request'), 1);
        expect(hub.maxDup, 1);
      });
    }

    test('two deletes on a 4-sample pickup -> [C01, C02]', () async {
      final (store, hub, d, s, pickup, _) = await sentDay(4);
      await store.deleteSample(d, s[1]);
      await store.moveSampleToRecentlyDeleted(d, s[2]);
      await store.retryOutbox();
      expect(pickup.samples.map((x) => x.setId), ['1', '2']); // +22 (Chris OK, Dec 23): plain sample number
      expect(pickup.samples.map((x) => x.testId), [s[0].id, s[3].id]);
      expect(hubPickupIds(hub, pickup), ['1', '2']); // +22 (Chris OK, Dec 23): plain sample number
      expect(hub.maxDup, 1);
    });

    test('offline delete: the hub delete is queued first; every send of the day (New Sample too) waits; after a restart it flushes in order once the delete succeeds', () async {
      final (store, hub, d, s, pickup, proj) = await sentDay(3);
      hub.online = false;
      final out = await store.deleteSample(d, s[1]);
      expect(out.queued, 1);
      expect(store.outbox.first.kind, 'delete', reason: 'queued before the renumbering');
      expect(store.dayHeldForDelete(d), isTrue);
      hub.online = true; // signal is back, but the delete has not gone yet
      final n = await store.addSample(d);
      expect(n.number, 3);
      n.truck = '29';
      final r = await store.sendSample(n);
      expect(r.queued, 1, reason: 'New Sample waits behind the delete');
      expect(hub.ops, isEmpty, reason: 'nothing written while the delete is pending');
      expect((await store.sendPickup(pickup, proj)).queued, 1);
      expect((await store.sendDay(d)).queued, greaterThanOrEqualTo(1));
      expect(hub.ops, isEmpty);
      // Restart with everything still queued.
      final back = testStore(hub: hub, docs: store.documentsDir);
      await back.load();
      back.pickupLookup = (id) => id == pickup.id ? (pickup, proj) : null;
      final bd = back.findDay(d.id)!.day;
      expect(back.dayHeldForDelete(bd), isTrue, reason: 'the hold survives a restart');
      await back.retryOutbox();
      expect(back.outbox, isEmpty);
      expect(hub.ops.first, 'delete:${s[1].id}', reason: 'the delete goes first');
      expect(hub.maxDup, 1, reason: 'never two rows with one field ID');
      expect(hub.count('concrete_sample'), 3);
      final ids = [for (final row in hub.rows.values.where((x) => x.recordType == 'concrete_sample')) row.sampleId]..sort();
      expect(ids, ['1', '2', '3']); // +22 (Chris OK, Dec 23): plain sample number
      expect(hubPickupIds(hub, pickup), ['1', '2']); // +22 (Chris OK, Dec 23): plain sample number
    });

    test('refused delete (403): the day stays held and says so; sends flush after the delete goes', () async {
      final (store, hub, d, s, _, _) = await sentDay(3);
      hub.refuseDeletes = true;
      final out = await store.deleteSample(d, s[1]);
      expect(out.error?.reason, SendFail.refused);
      expect(store.dayHeldForDelete(d), isTrue);
      expect(store.dayDeleteRefused(d), isTrue);
      final r = await store.sendSample(s[2]);
      expect(r.queued, 1);
      expect(r.error?.message, heldForDeleteMessage);
      await store.retryOutbox(now: DateTime.now().add(const Duration(hours: 2)));
      expect(hub.ops.where((o) => o.startsWith('upsert')), isEmpty, reason: 'nothing goes while the delete is refused');
      expect(store.dayHeldForDelete(d), isTrue);
      hub.refuseDeletes = false;
      await store.retryOutbox(now: DateTime.now().add(const Duration(hours: 4)));
      expect(store.outbox, isEmpty);
      expect(store.dayHeldForDelete(d), isFalse);
      expect(hub.maxDup, 1);
      expect((hub.rows['concrete_sample|${s[2].id}']!.details['sample'] as Map)['number'], 2);
    });

    testWidgets("refused delete: the day's banner shows 'Hub delete failed, sends are held.'", (tester) async {
      late FieldStore store;
      late FieldDay d;
      await tester.runAsync(() async {
        final (st, hub, day, s, _, _) = await sentDay(3);
        store = st;
        d = day;
        hub.refuseDeletes = true;
        await store.deleteSample(d, s[1]);
      });
      tester.view.physicalSize = const Size(780, 3000);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(theme: merkTheme(), home: DayScreen(store: store, day: d)));
      await tester.pump();
      expect(find.text(heldForDeleteMessage), findsOneWidget);
      expect(find.byKey(const ValueKey('send-banner')), findsOneWidget);
    });

    test('restore before the delete flushes, new number: the delete still goes first, then the neighbour, then the restored sample; back on its pickup', () async {
      final (store, hub, d, s, pickup, _) = await sentDay(3);
      hub.online = false;
      await store.moveSampleToRecentlyDeleted(d, s[1]);
      expect(store.outbox.first.kind, 'delete');
      expect(pickup.samples.map((x) => x.testId), [s[0].id, s[2].id]);
      await store.restoreSample(d, s[1]);
      expect(s[1].number, 3);
      expect(store.outbox.first.kind, 'delete', reason: 'kept first: cancelling it would leave two C03 rows for a moment');
      final kinds = [for (final o in store.outbox) '${o.kind}:${o.id}'];
      expect(kinds.indexOf('sample:${s[2].id}'), lessThan(kinds.indexOf('sample:${s[1].id}')));
      expect(pickup.samples.map((x) => x.testId), [s[0].id, s[2].id, s[1].id], reason: 'back on its pickup, in number order');
      expect(pickup.samples.map((x) => x.setId), ['1', '2', '3']); // +22 (Chris OK, Dec 23): plain sample number
      hub.online = true;
      await store.retryOutbox();
      expect(store.outbox, isEmpty);
      expect(hub.maxDup, 1);
      expect(hub.count('concrete_sample'), 3);
      expect((hub.rows['concrete_sample|${s[1].id}']!.details['sample'] as Map)['number'], 3);
      expect(hubPickupIds(hub, pickup), ['1', '2', '3']); // +22 (Chris OK, Dec 23): plain sample number
    });

    test('restore before the delete flushes, same number: r4, the delete still goes first, then the sample again', () async {
      final (store, hub, d, s, pickup, _) = await sentDay(3);
      hub.online = false;
      await store.moveSampleToRecentlyDeleted(d, s[2]);
      await store.restoreSample(d, s[2]);
      expect(s[2].number, 3);
      expect(store.outbox.first.kind, 'delete', reason: 'kept: its hub rows may carry an older number');
      expect(store.dayHeldForDelete(d), isTrue);
      hub.online = true;
      await store.retryOutbox();
      expect(store.outbox, isEmpty);
      final i = hub.ops.indexOf('delete:${s[2].id}');
      expect(i, greaterThanOrEqualTo(0));
      expect(hub.ops.indexOf('upsert:concrete_sample|${s[2].id}'), greaterThan(i));
      expect(hub.maxDup, 1);
      expect(hub.count('concrete_sample'), 3);
      expect(hubPickupIds(hub, pickup), ['1', '2', '3']); // +22 (Chris OK, Dec 23): plain sample number
    });
  });

  group('r4: a day\'s sample sends always go in ascending sample number', () {
    Future<(FieldStore, DupHub, FieldDay, List<FieldSample>)> sentDay(int n) async {
      final h = DupHub();
      final store = testStore(hub: h);
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'WO1-26-31540');
      final s = [for (var i = 0; i < n; i++) await store.addSample(d)];
      for (final x in s) {
        x.truck = '2${x.number}';
        x.times[TruckTime.cast] = DateTime(2026, 11, 28, 6);
        expect((await store.sendSample(x)).error, isNull);
      }
      expect(store.outbox, isEmpty);
      h.ops.clear();
      return (store, h, d, s);
    }

    List<String> sampleUps(DupHub h) => [for (final o in h.ops) if (o.startsWith('upsert:concrete_sample|')) o.substring('upsert:concrete_sample|'.length)];

    for (final rd in [false, true]) {
      test('R1: online delete of 1 (rd=$rd), then New Sample + Send: the resends went first, never two rows with one ID', () async {
        final (store, hub, d, s) = await sentDay(3);
        if (rd) {
          await store.moveSampleToRecentlyDeleted(d, s[0]);
        } else {
          await store.deleteSample(d, s[0]);
        }
        expect(store.outbox, isEmpty, reason: 'the day retried right after the delete');
        expect(sampleUps(hub), [s[1].id, s[2].id]);
        final x = await store.addSample(d);
        x.truck = '99';
        x.times[TruckTime.cast] = DateTime(2026, 11, 28, 7);
        expect((await store.sendSample(x)).error, isNull);
        expect(x.number, 3);
        expect(hub.maxDup, 1);
        expect(hub.count('concrete_sample'), 3);
      });
    }

    test('R1b: a direct Send flushes the day\'s queued resends first, in number order', () async {
      final (store, hub, d, s) = await sentDay(4);
      hub.online = false;
      s[3].truck = '77';
      await store.changed();
      await store.sendSample(s[3]);
      s[1].truck = '78';
      await store.changed();
      await store.sendSample(s[1]);
      hub.online = true;
      s[2].truck = '79';
      await store.changed();
      expect((await store.sendSample(s[2])).error, isNull);
      expect(sampleUps(hub), [s[1].id, s[2].id, s[3].id], reason: 'queued 4 and 2 plus this 3 went as 2, 3, 4');
      expect(store.outbox, isEmpty);
    });

    test('R4: offline edit + Send of 2, offline delete of 1, then online: delete, then 1, 2, 3 in order', () async {
      final (store, hub, d, s) = await sentDay(4);
      hub.online = false;
      s[1].truck = '77';
      await store.changed();
      await store.sendSample(s[1]);
      await store.deleteSample(d, s[0]);
      hub.online = true;
      await store.retryOutbox();
      expect(hub.ops.first, 'delete:${s[0].id}');
      expect(sampleUps(hub), [s[1].id, s[2].id, s[3].id]);
      expect(hub.maxDup, 1);
      expect(store.outbox, isEmpty);
    });

    test('R4b: same, and the signal drops right after the first resend: still no two rows with one ID; the rest go later', () async {
      final (store, hub, d, s) = await sentDay(4);
      hub.online = false;
      s[1].truck = '77';
      await store.changed();
      await store.sendSample(s[1]);
      await store.deleteSample(d, s[0]);
      hub.online = true;
      hub.offAfterUps = 1;
      await store.retryOutbox();
      expect(hub.maxDup, 1);
      expect([for (final r in hub.rows.values) if (r.recordType == 'concrete_sample') r.sampleId]..sort(), ['1', '3', '4']); // +22 (Chris OK, Dec 23): plain sample number
      expect(store.outbox.where((o) => o.kind == 'sample').length, 2);
      hub.online = true;
      await store.retryOutbox();
      expect(hub.maxDup, 1);
      expect(store.outbox, isEmpty);
      expect([for (final r in hub.rows.values) if (r.recordType == 'concrete_sample') r.sampleId]..sort(), ['1', '2', '3']); // +22 (Chris OK, Dec 23): plain sample number
    });

    test('a refused resend holds the higher numbers of its day (no two rows with one ID)', () async {
      final (store, hub, d, s) = await sentDay(4);
      hub.online = false;
      await store.deleteSample(d, s[0]);
      hub.online = true;
      hub.refuseUps = true;
      await store.retryOutbox();
      hub.refuseUps = false;
      expect(store.outbox.where((o) => o.kind == 'sample').length, 3, reason: 'the first refused, 2 and 3 wait behind it');
      expect(hub.maxDup, 1);
      for (final o in store.outbox) {
        o.lastAttemptAt = null;
      }
      await store.retryOutbox();
      expect(store.outbox, isEmpty);
      expect(hub.maxDup, 1);
    });

    test('moved to Recently Deleted, restored, moved again and restored before the delete goes: the delete still goes first', () async {
      final (store, hub, d, s) = await sentDay(4);
      hub.online = false;
      await store.moveSampleToRecentlyDeleted(d, s[0]);
      await store.restoreSample(d, s[0]);
      expect(s[0].number, 4);
      await store.moveSampleToRecentlyDeleted(d, s[0]);
      await store.restoreSample(d, s[0]);
      expect(s[0].number, 4, reason: 'same number as in Recently Deleted, but its hub rows still say C01');
      expect(store.outbox.first.kind, 'delete');
      hub.online = true;
      await store.retryOutbox();
      expect(store.outbox, isEmpty);
      expect(hub.maxDup, 1);
      expect(hub.rows['concrete_sample|${s[0].id}']!.sampleId, '4'); // +22 (Chris OK, Dec 23): plain sample number
    });

    test('lab email: each line is labelled with its field sample ID number, not its place on the pickup', () {
      final pu = pm.Pickup(id: 'pk9', projectId: 'pp1', title: 'Pickup', jobSite: 'Harbor Blvd Bridge', workOrder: 'WO1-26-31540', date: DateTime(2026, 11, 28), dayId: '', samples: [
        pm.Sample(id: 'a', mixId: 'm', sets: 1, perSet: 4, castAt: DateTime(2026, 11, 28, 6), testId: 't2', setId: 'WO1-26-31540-C02'),
        pm.Sample(id: 'b', mixId: 'm', sets: 1, perSet: 4, castAt: DateTime(2026, 11, 28, 6), testId: 't3', setId: 'WO1-26-31540-C03'),
      ]);
      final text = pkr.buildReport(pickup: pu, project: pm.Project(id: 'pp1', name: 'Harbor Blvd Bridge', number: '260412.1'));
      expect(RegExp(r'^Sample \d+$', multiLine: true).allMatches(text).map((m) => m.group(0)).toList(), ['Sample 2', 'Sample 3']);
      final plain = pm.Pickup(id: 'pk8', projectId: 'pp1', title: 'Pickup', jobSite: 'x', workOrder: '', date: DateTime(2026, 11, 28), dayId: '', samples: [
        pm.Sample(id: 'c', mixId: 'm', sets: 1, perSet: 4, castAt: DateTime(2026, 11, 28, 6)),
        pm.Sample(id: 'd', mixId: 'm', sets: 1, perSet: 4, castAt: DateTime(2026, 11, 28, 6)),
      ]);
      final t2 = pkr.buildReport(pickup: plain, project: pm.Project(id: 'pp1', name: 'x', number: ''));
      expect(RegExp(r'^Sample \d+$', multiLine: true).allMatches(t2).map((m) => m.group(0)).toList(), ['Sample 1', 'Sample 2'], reason: 'no field ID: by position, as before');
    });
  });
}
