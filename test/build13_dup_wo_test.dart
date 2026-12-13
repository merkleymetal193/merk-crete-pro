// 1.0.0+13 (BeeBoop review, Dec 13): a typed WO already on a different Master
// record is not written onto the linked Pending record; the send is held with
// "That WO is already on another Master record. Check the WO number." and goes
// once the WO is corrected. Real gateway, fake hub only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/models.dart' as pm;
import 'package:merk_field/remote/remote_service.dart';
import 'package:merk_field/screens/day_screen.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/voice/voice_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'http_fake_hub.dart';

const _pending = {'id': 'wo-d', 'project_id': 'pr-prado', 'wo_number': 'D-77'};
const _other = {'id': 'wo-x', 'project_id': 'pr-x', 'wo_number': 'WO3-26-09999'};
const _otherZero = {'id': 'wo-z', 'project_id': 'pr-x', 'wo_number': 'W03-26-09999'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(SupabaseHubGateway, HttpFakeHub)> gateway(List<Map<String, dynamic>> wos) async {
    final hub = HttpFakeHub()..workOrders = [for (final w in wos) Map<String, dynamic>.of(w)];
    final c = hub.newClient();
    await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
    return (SupabaseHubGateway(client: c), hub);
  }

  /// Day linked to the Pending record wo-d, then [typed] entered on it.
  Future<(FieldStore, FieldDay, FieldSample, HttpFakeHub)> day(List<Map<String, dynamic>> wos, String typed) async {
    final (g, hub) = await gateway(wos);
    final store = FieldStore(hub: g, documentsDir: Directory.systemTemp.createTempSync('crete-13b'), remote: RemoteService(), voice: VoiceEngine());
    final p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: '26-0412');
    store.projects = [p];
    final d = await store.addDay(p, date: DateTime(2026, 12, 10), workOrderId: 'wo-d');
    final s = await store.addSample(d);
    s.truck = '31';
    await store.editDay(d, date: d.date, woNumber: typed);
    return (store, d, s, hub);
  }

  final held = throwsA(isA<SendError>().having((e) => e.detail, 'detail', woOnOtherRecordDetail).having((e) => e.message, 'message', woOnOtherRecordMessage));

  test('the message is exactly the approved text', () {
    expect(const SendError(SendFail.noWorkOrder, woOnOtherRecordDetail).message, 'That WO is already on another Master record. Check the WO number.');
  });

  test('gateway: typed WO on another record -> held, nothing written', () async {
    final (g, hub) = await gateway([_pending, _other]);
    await expectLater(g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999'), held);
    expect(hub.woWrites, isEmpty);
  });

  test('gateway: WO3 typed, other record stores W03 -> same WO, held, nothing written', () async {
    final (g, hub) = await gateway([_pending, _otherZero]);
    await expectLater(g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999'), held);
    expect(hub.woWrites, isEmpty);
  });

  test('gateway: W03 typed, other record stores WO3 -> same WO, held, nothing written', () async {
    final (g, hub) = await gateway([_pending, _other]);
    await expectLater(g.resolve(workOrderId: 'wo-d', woNumber: 'W03-26-09999'), held);
    expect(hub.woWrites, isEmpty);
  });

  test('gateway: the typed WO is not on any other record -> written onto the linked record, as before', () async {
    final (g, hub) = await gateway([_pending, _other]);
    final t = await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-08888');
    expect(t.workOrderId, 'wo-d');
    expect(hub.woWrites, ['wo-d=WO3-26-08888']);
  });

  test('gateway: the linked record itself already has the typed WO (W03 form) -> not "another" record', () async {
    final (g, hub) = await gateway([
      {'id': 'wo-d', 'project_id': 'pr-prado', 'wo_number': 'W03-26-09999'},
    ]);
    expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d');
    expect(hub.woWrites, isEmpty);
  });

  test('day send: held, nothing sent, the banner shows the message; corrected WO -> sends and the hold clears', () async {
    final (store, d, s, hub) = await day([_pending, _other], 'WO3-26-09999');
    final r = await store.sendDay(d);
    expect(r.error?.detail, woOnOtherRecordDetail);
    expect(sendBanner(r), contains('That WO is already on another Master record. Check the WO number.'));
    expect(hub.tests, isEmpty);
    expect(hub.woWrites, isEmpty);
    expect(s.sentAt, isNull);
    expect(d.workOrderId, 'wo-d');
    // Correct the WO to one no other record has.
    await store.editDay(d, date: d.date, woNumber: 'WO3-26-08888');
    final r2 = await store.sendDay(d);
    expect(r2.error, isNull);
    expect(hub.tests.where((x) => x['record_type'] == 'concrete_sample').single['work_order_id'], 'wo-d');
    expect(hub.woWrites, ['wo-d=WO3-26-08888']);
    expect(store.outbox.where((o) => o.id == s.id), isEmpty);
  });

  test('sample send queued from before: retry holds it, then sends once the WO is corrected', () async {
    final (store, d, s, hub) = await day([_pending, _otherZero], 'WO3-26-09999');
    hub.offline = true;
    expect((await store.sendSample(s)).queued, 1);
    hub.offline = false;
    expect(await store.retryOutbox(), 0);
    expect(store.outbox.any((o) => o.kind == 'sample' && o.id == s.id), isTrue, reason: 'held, still queued');
    expect(hub.tests, isEmpty);
    expect(hub.woWrites, isEmpty);
    await store.editDay(d, date: d.date, woNumber: 'WO3-26-08888');
    await store.retryOutbox();
    expect(s.sentAt, isNotNull);
    expect(store.outbox.where((o) => o.id == s.id), isEmpty);
    expect(hub.woWrites, ['wo-d=WO3-26-08888']);
  });

  test('pickup from the linked day: held the same way, nothing written', () async {
    final (store, d, _, hub) = await day([_pending, _otherZero], 'WO3-26-09999');
    final r = await store.sendPickup(pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id), pm.Project(id: 'pp1', name: 'Prado Dam Spillway'));
    expect(r.error?.detail, woOnOtherRecordDetail);
    expect(hub.tests, isEmpty);
    expect(hub.woWrites, isEmpty);
    // Still held: a retry sends nothing, writes nothing, and queues nothing.
    expect(await store.retryOutbox(), 0);
    expect(hub.tests, isEmpty);
    expect(hub.woWrites, isEmpty);
    expect(store.needsWorkOrder('pickup', 'pk1'), isTrue, reason: 'the pickup is still held (needs a work order)');
    await store.editDay(d, date: d.date, woNumber: 'WO3-26-08888');
    final r2 = await store.sendPickup(pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id), pm.Project(id: 'pp1', name: 'Prado Dam Spillway'));
    expect(r2.error, isNull);
  });
  group('same job, two skills: same project and same date is not a duplicate', () {
    const linked = {'id': 'wo-d', 'project_id': 'pr-prado', 'wo_number': 'D-77', 'work_date': '2026-12-10'};

    test('gateway: other record same project and same date -> allowed, WO written onto the linked record', () async {
      final (g, hub) = await gateway([linked, {..._other, 'project_id': 'pr-prado', 'work_date': '2026-12-10'}]);
      final t = await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999');
      expect(t.workOrderId, 'wo-d');
      expect(hub.woWrites, ['wo-d=WO3-26-09999']);
    });

    test('gateway: other record same project and date, stored as W03 -> allowed', () async {
      final (g, hub) = await gateway([linked, {..._otherZero, 'project_id': 'pr-prado', 'work_date': '2026-12-10'}]);
      expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d');
      expect(hub.woWrites, ['wo-d=WO3-26-09999']);
    });

    test('day send: same project and date -> sent to the linked record, WO written', () async {
      final (store, d, s, hub) = await day([linked, {..._other, 'project_id': 'pr-prado', 'work_date': '2026-12-10'}], 'WO3-26-09999');
      final r = await store.sendDay(d);
      expect(r.error, isNull);
      expect(hub.tests.where((x) => x['record_type'] == 'concrete_sample').single['work_order_id'], 'wo-d');
      expect(hub.woWrites, ['wo-d=WO3-26-09999']);
      expect(s.sentAt, isNotNull);
    });

    test('gateway: other record on a different project (same date) -> held, nothing written', () async {
      final (g, hub) = await gateway([linked, {..._other, 'project_id': 'pr-x', 'work_date': '2026-12-10'}]);
      await expectLater(g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999'), held);
      expect(hub.woWrites, isEmpty);
    });

    test('gateway: other record on a different date (same project) -> held, nothing written', () async {
      final (g, hub) = await gateway([linked, {..._other, 'project_id': 'pr-prado', 'work_date': '2026-12-11'}]);
      await expectLater(g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999'), held);
      expect(hub.woWrites, isEmpty);
    });

    test('gateway: one same-job record and one on another date -> held (any duplicate holds)', () async {
      final (g, hub) = await gateway([
        linked,
        {..._other, 'project_id': 'pr-prado', 'work_date': '2026-12-10'},
        {..._otherZero, 'id': 'wo-q', 'project_id': 'pr-prado', 'work_date': '2026-12-12'},
      ]);
      await expectLater(g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999'), held);
      expect(hub.woWrites, isEmpty);
    });

    test('day send: different date -> held, nothing sent, banner shows the message', () async {
      final (store, d, s, hub) = await day([linked, {..._other, 'project_id': 'pr-prado', 'work_date': '2026-12-11'}], 'WO3-26-09999');
      final r = await store.sendDay(d);
      expect(r.error?.detail, woOnOtherRecordDetail);
      expect(sendBanner(r), contains(woOnOtherRecordMessage));
      expect(hub.tests, isEmpty);
      expect(hub.woWrites, isEmpty);
    });
  });

  group('1.0.0+13 QA fixes: the same WO written another way, and missing dates', () {
    const linked = {'id': 'wo-d', 'project_id': 'pr-prado', 'wo_number': 'D-77', 'work_date': '2026-12-10'};

    test('a record with a letter O in the digits (WO3-26-O9999) is a different number: not a duplicate', () async {
      final (g, hub) = await gateway([linked, {'id': 'wo-q', 'project_id': 'pr-x', 'wo_number': 'WO3-26-O9999', 'work_date': '2026-12-10'}]);
      expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d');
      expect(hub.woWrites, ['wo-d=WO3-26-09999']);
    });

    for (final stored in ['wo3-26-09999', ' WO3-26-09999 ', 'w03-26-09999', ' wo3-26-09999']) {
      test('other record on another project stored as "$stored" -> held, nothing written', () async {
        final (g, hub) = await gateway([linked, {..._other, 'wo_number': stored, 'work_date': '2026-12-10'}]);
        await expectLater(g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999'), held);
        expect(hub.woWrites, isEmpty);
      });
    }

    test('typed in lowercase and with spaces: the same WO as the stored one -> held', () async {
      final (g, hub) = await gateway([linked, {..._other, 'work_date': '2026-12-10'}]);
      await expectLater(g.resolve(workOrderId: 'wo-d', woNumber: ' wo3-26-09999 '), held);
      expect(hub.woWrites, isEmpty);
    });

    test('lowercase on the same project and date is the same job: allowed', () async {
      final (g, hub) = await gateway([linked, {..._other, 'wo_number': 'wo3-26-09999', 'project_id': 'pr-prado', 'work_date': '2026-12-10'}]);
      expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d');
      expect(hub.woWrites, ['wo-d=WO3-26-09999']);
    });

    test('the other record has no work_date, the linked one has: held (same project)', () async {
      final (g, hub) = await gateway([linked, {..._other, 'project_id': 'pr-prado', 'work_date': null}]);
      await expectLater(g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999'), held);
      expect(hub.woWrites, isEmpty);
    });

    test('the linked record has no work_date, the other one has: held (same project)', () async {
      final (g, hub) = await gateway([
        {...linked, 'work_date': null},
        {..._other, 'project_id': 'pr-prado', 'work_date': '2026-12-10'},
      ]);
      await expectLater(g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999'), held);
      expect(hub.woWrites, isEmpty);
    });

    test('neither record has a work_date, same project: the same job (allowed)', () async {
      final (g, hub) = await gateway([
        {...linked, 'work_date': null},
        {..._other, 'project_id': 'pr-prado', 'work_date': null},
      ]);
      expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d');
      expect(hub.woWrites, ['wo-d=WO3-26-09999']);
    });
  });
}
