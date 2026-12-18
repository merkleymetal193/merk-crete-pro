// 1.0.0+13 (BeeBoop review, Dec 13): a typed WO already on a different Master
// record is not written onto the linked Pending record; the send is held with
// "That WO is already on another Master record. Check the WO number." and goes
// once the WO is corrected. Real gateway, fake hub only.
// 1.0.0+18 r2 (BeeBoop under Chris, Dec 16): the hold is gone; the hold tests
// below are replaced by no-hold tests (approved hold-test edit). The WO is
// still never written onto the linked record.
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


  test('the message is exactly the approved text', () {
    expect(const SendError(SendFail.noWorkOrder, woOnOtherRecordDetail).message, 'That WO is already on another Master record. Check the WO number.');
  });

  test('gateway: typed WO on another record -> 1.0.0+18 r2: not held, sent to the linked record, nothing written', () async {
    final (g, hub) = await gateway([_pending, _other]);
    expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d'); // 1.0.0+18 r2: no hold
    expect(hub.woWrites, isEmpty);
  });

  test('gateway: WO3 typed, other record stores W03 -> same WO, 1.0.0+18 r2: not held, sent to the linked record, nothing written', () async {
    final (g, hub) = await gateway([_pending, _otherZero]);
    expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d'); // 1.0.0+18 r2: no hold
    expect(hub.woWrites, isEmpty);
  });

  test('gateway: W03 typed, other record stores WO3 -> same WO, 1.0.0+18 r2: not held, sent to the linked record, nothing written', () async {
    final (g, hub) = await gateway([_pending, _other]);
    expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'W03-26-09999')).workOrderId, 'wo-d'); // 1.0.0+18 r2: no hold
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

  // 1.0.0+18 r2 (BeeBoop under Chris, Dec 16: "a missing, unmatched or
  // rejected WO never holds a send"): the three store hold tests that were
  // here are replaced (approved hold-test edit) by no-hold tests.
  test('day send: 1.0.0+18 r2 not held: sent to the linked record now, the WO is not written onto it, no message', () async {
    final (store, d, s, hub) = await day([_pending, _other], 'WO3-26-09999');
    final r = await store.sendDay(d);
    expect(r.error, isNull);
    expect(hub.tests.where((x) => x['record_type'] == 'concrete_sample').single['work_order_id'], 'wo-d');
    expect(hub.woWrites, isEmpty, reason: 'data kept as is: the WO on another record is never written onto this one');
    expect(s.sentAt, isNotNull);
    expect(d.workOrderId, 'wo-d');
    expect(d.woNumber, 'WO3-26-09999', reason: 'the typed WO stays as typed');
  });

  test('sample send queued from before: 1.0.0+18 r2 the retry sends it (not held)', () async {
    final (store, d, s, hub) = await day([_pending, _otherZero], 'WO3-26-09999');
    hub.offline = true;
    expect((await store.sendSample(s)).queued, 1);
    hub.offline = false;
    await store.retryOutbox();
    expect(s.sentAt, isNotNull);
    expect(store.outbox.where((o) => o.id == s.id), isEmpty);
    expect(hub.tests.where((x) => x['record_type'] == 'concrete_sample').single['work_order_id'], 'wo-d');
    expect(hub.woWrites, isEmpty);
  });

  test('pickup from the linked day: 1.0.0+18 r2 sent now (not held), nothing written', () async {
    final (store, d, _, hub) = await day([_pending, _otherZero], 'WO3-26-09999');
    final r = await store.sendPickup(pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', workOrder: '', dayId: d.id), pm.Project(id: 'pp1', name: 'Prado Dam Spillway'));
    expect(r.error, isNull);
    expect(hub.tests.where((x) => x['record_type'] == 'pickup_request'), isNotEmpty);
    expect(hub.woWrites, isEmpty);
    expect(store.needsWorkOrder('pickup', 'pk1'), isFalse);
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

    test('gateway: other record on a different project (same date) -> 1.0.0+18 r2: not held, sent to the linked record, nothing written', () async {
      final (g, hub) = await gateway([linked, {..._other, 'project_id': 'pr-x', 'work_date': '2026-12-10'}]);
      expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d'); // 1.0.0+18 r2: no hold
      expect(hub.woWrites, isEmpty);
    });

    test('gateway: other record on a different date (same project) -> 1.0.0+18 r2: not held, sent to the linked record, nothing written', () async {
      final (g, hub) = await gateway([linked, {..._other, 'project_id': 'pr-prado', 'work_date': '2026-12-11'}]);
      expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d'); // 1.0.0+18 r2: no hold
      expect(hub.woWrites, isEmpty);
    });

    test('gateway: one same-job record and one on another date -> 1.0.0+18 r2: not held (a duplicate never holds)', () async {
      final (g, hub) = await gateway([
        linked,
        {..._other, 'project_id': 'pr-prado', 'work_date': '2026-12-10'},
        {..._otherZero, 'id': 'wo-q', 'project_id': 'pr-prado', 'work_date': '2026-12-12'},
      ]);
      expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d'); // 1.0.0+18 r2: no hold
      expect(hub.woWrites, isEmpty);
    });

    test('day send: different date -> 1.0.0+18 r2 not held: sent to the linked record, nothing written, no message', () async {
      final (store, d, s, hub) = await day([linked, {..._other, 'project_id': 'pr-prado', 'work_date': '2026-12-11'}], 'WO3-26-09999');
      final r = await store.sendDay(d);
      expect(r.error, isNull);
      expect(hub.tests.where((x) => x['record_type'] == 'concrete_sample').single['work_order_id'], 'wo-d');
      expect(hub.woWrites, isEmpty);
      expect(s.sentAt, isNotNull);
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
      test('other record on another project stored as "$stored" -> 1.0.0+18 r2: not held, sent to the linked record, nothing written', () async {
        final (g, hub) = await gateway([linked, {..._other, 'wo_number': stored, 'work_date': '2026-12-10'}]);
        expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d'); // 1.0.0+18 r2: no hold
        expect(hub.woWrites, isEmpty);
      });
    }

    test('typed in lowercase and with spaces: the same WO as the stored one -> 1.0.0+18 r2: not held', () async {
      final (g, hub) = await gateway([linked, {..._other, 'work_date': '2026-12-10'}]);
      expect((await g.resolve(workOrderId: 'wo-d', woNumber: ' wo3-26-09999 ')).workOrderId, 'wo-d'); // 1.0.0+18 r2: no hold
      expect(hub.woWrites, isEmpty);
    });

    test('lowercase on the same project and date is the same job: allowed', () async {
      final (g, hub) = await gateway([linked, {..._other, 'wo_number': 'wo3-26-09999', 'project_id': 'pr-prado', 'work_date': '2026-12-10'}]);
      expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d');
      expect(hub.woWrites, ['wo-d=WO3-26-09999']);
    });

    test('the other record has no work_date, the linked one has: 1.0.0+18 r2: not held (same project)', () async {
      final (g, hub) = await gateway([linked, {..._other, 'project_id': 'pr-prado', 'work_date': null}]);
      expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d'); // 1.0.0+18 r2: no hold
      expect(hub.woWrites, isEmpty);
    });

    test('the linked record has no work_date, the other one has: 1.0.0+18 r2: not held (same project)', () async {
      final (g, hub) = await gateway([
        {...linked, 'work_date': null},
        {..._other, 'project_id': 'pr-prado', 'work_date': '2026-12-10'},
      ]);
      expect((await g.resolve(workOrderId: 'wo-d', woNumber: 'WO3-26-09999')).workOrderId, 'wo-d'); // 1.0.0+18 r2: no hold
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
