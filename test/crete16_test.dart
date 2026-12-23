// 1.0.0+16 (Patch, Dec 15): Chris's approved behaviors, each with a test
// that goes red when the behavior is removed (GR-7).
// Fix 1 (Chris, 8:24 PM): "I think it never holds off a send, just once its
// filled out it gets sent everywhere needed".
// Fix 2: the cast date follows the actual cast time (real Dec 11 night job).
// Real gateway, fake hub only. No hub contact.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/from_day.dart';
import 'package:merk_field/pickup/store.dart';
import 'package:merk_field/remote/remote_service.dart';
import 'package:merk_field/report.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/voice/voice_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'http_fake_hub.dart';

const _wo = {'id': 'wo-31678', 'project_id': 'pr-57', 'wo_number': 'WO1-26-31678', 'work_date': '2026-12-11'};
const _other = {'id': 'wo-other', 'project_id': 'pr-57', 'wo_number': 'WO1-26-00002', 'work_date': '2026-12-11'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(FieldStore, FieldProject, FieldDay, FieldSample, HttpFakeHub, Directory)> setup(List<Map<String, dynamic>> wos, {String typed = 'WO1-26-31678'}) async {
    final hub = HttpFakeHub()..workOrders = [for (final w in wos) Map<String, dynamic>.of(w)];
    final c = hub.newClient();
    await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
    final dir = Directory.systemTemp.createTempSync('crete16');
    final store = FieldStore(hub: SupabaseHubGateway(client: c), documentsDir: dir, remote: RemoteService(), voice: VoiceEngine());
    final p = FieldProject(id: 'p1', name: 'SR 57-60', number: '230383.1');
    store.projects = [p];
    final d = await store.addDay(p, date: DateTime(2026, 12, 11), woNumber: typed);
    final s = await store.addSample(d);
    s.truck = '1963';
    return (store, p, d, s, hub, dir);
  }

  List<Map<String, dynamic>> rows(HttpFakeHub h, String type) => [for (final t in h.tests) if (t['record_type'] == type) t];

  group('Fix 1: a missing Master WO never holds a send', () {
    test('typed real WO not in Master: the sample goes now (no hold, no badge), unlinked', () async {
      final (s, _, d, x, hub, _) = await setup([]);
      final r = await s.sendSample(x);
      expect(r.error, isNull);
      expect(r.sent, 1);
      expect(rows(hub, 'concrete_sample').single['work_order_id'], isNull);
      expect(rows(hub, 'concrete_sample').single['details']['work_order_number'], 'WO1-26-31678');
      expect(s.needsWorkOrder('sample', x.id), isFalse);
      expect(x.isSentAndCurrent, isTrue);
    });

    test('blank WO, project number, nothing in Master: the day send goes now, notes too', () async {
      final (s, _, d, x, hub, _) = await setup([], typed: '');
      d.notes = 'Night pour';
      final r = await s.sendDay(d);
      expect(r.error, isNull);
      expect(r.sent, 1);
      expect(rows(hub, 'concrete_sample'), hasLength(1));
      expect(rows(hub, 'field_day_notes'), hasLength(1));
      expect(s.outbox, isEmpty);
    });

    test('the WO shows up in Master later: one retry sends everything again, linked, same rows', () async {
      final (s, _, d, x, hub, _) = await setup([]);
      d.notes = 'Night pour';
      await s.sendDay(d);
      expect(rows(hub, 'concrete_sample').single['work_order_id'], isNull);
      // Still not in Master: retry only looks; nothing is written again.
      final writes = hub.testWrites;
      await s.retryOutbox(now: DateTime.now().add(const Duration(hours: 1)));
      expect(hub.testWrites, writes);
      expect(rows(hub, 'concrete_sample').single['work_order_id'], isNull);
      // Office adds it: one retry links every row.
      hub.workOrders = [Map<String, dynamic>.of(_wo)];
      await s.retryOutbox(now: DateTime.now().add(const Duration(hours: 2)));
      expect(rows(hub, 'concrete_sample').single['work_order_id'], 'wo-31678');
      expect(rows(hub, 'concrete_sample_review').single['work_order_id'], 'wo-31678');
      expect(rows(hub, 'field_day_notes').single['work_order_id'], 'wo-31678');
      expect(d.workOrderId, 'wo-31678');
      expect(s.outbox, isEmpty);
      expect(rows(hub, 'concrete_sample'), hasLength(1), reason: 'same row, never a second copy');
    });

    test('Pending day filled from Master later: everything already sent goes again on that WO', () async {
      final (s, p, d, x, hub, _) = await setup([], typed: '');
      await s.sendSample(x);
      expect(rows(hub, 'concrete_sample').single['work_order_id'], isNull);
      hub.workOrders = [Map<String, dynamic>.of(_wo)];
      await s.fillDayFromMaster(p, d, workOrderId: 'wo-31678', woNumber: 'WO1-26-31678');
      await s.retryOutbox(now: DateTime.now().add(const Duration(minutes: 2)));
      expect(rows(hub, 'concrete_sample').single['work_order_id'], 'wo-31678');
    });

    // 1.0.0+18 r2 (Chris, Dec 16: "leave nothing"; hub unfiled folder): the
    // picture-hold test that was here is replaced (approved hold-test edit).
    test('1.0.0+18 r2: pictures go now to the unfiled folder, then move to the project folder with the link (same row)', () async {
      final (s, _, d, x, hub, dir) = await setup([]);
      File.fromUri(dir.uri.resolve('t.jpg')).writeAsBytesSync([1, 2, 3]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 't.jpg', name: 't.jpg'));
      expect((await s.sendSample(x)).error, isNull);
      expect(hub.uploads.keys.single, startsWith('co-1/unfiled/'));
      hub.workOrders = [Map<String, dynamic>.of(_wo)];
      await s.retryOutbox(now: DateTime.now().add(const Duration(minutes: 2)));
      expect(hub.uploads, hasLength(1));
      expect(hub.uploads.keys.single, isNot(contains('/unfiled/')));
      expect(rows(hub, 'concrete_sample').single['work_order_id'], 'wo-31678');
    });

    // 1.0.0+18 r2 (BeeBoop under Chris, Dec 16): the hold test that was here
    // is replaced (approved hold-test edit): a different real WO never holds.
    test('1.0.0+18 r2: a linked record that already has a different real WO no longer stops the send', () async {
      final (s, _, d, x, hub, _) = await setup([_other], typed: 'WO1-26-31678');
      d.workOrderId = 'wo-other';
      final r = await s.sendSample(x);
      expect(r.error, isNull);
      expect(rows(hub, 'concrete_sample').single['work_order_id'], 'wo-other');
      expect(d.woNumber, 'WO1-26-31678', reason: 'data kept as is');
    });

    // 1.0.0+18: the pickup-hold test that was here is replaced (Chris approved) by
    // crete18_test.dart Item 2: a pickup naming a real WO not in Master is sent now.
  });

  group('Fix 2: cast date follows the actual cast time (real Dec 11 values)', () {
    final day = FieldDay(id: 'd11', date: DateTime(2026, 12, 11));
    final proj = FieldProject(id: 'p1', name: 'SR 57-60', number: '230383.1');
    FieldSample s1() => FieldSample(id: 'hp02pfoa1o4', number: 1)
      ..times[TruckTime.placed] = DateTime(2026, 12, 11, 23, 20)
      ..times[TruckTime.sampled] = DateTime(2026, 12, 11, 23, 26, 19, 399, 415)
      ..times[TruckTime.cast] = DateTime(2026, 12, 12, 23, 35); // typed across midnight
    FieldSample s3() => FieldSample(id: 'hp0f9ulwhzh', number: 3)
      ..times[TruckTime.arrived] = DateTime(2026, 12, 12, 5, 16, 59, 677)
      ..times[TruckTime.placed] = DateTime(2026, 12, 12, 5, 24)
      ..times[TruckTime.sampled] = DateTime(2026, 12, 12, 5, 31, 50, 175, 348);

    test('sample 1 (cast typed 11:35 PM, date box kept 12/12): Date cast 12/11/26', () {
      expect(effectiveCastAt(s1()), DateTime(2026, 12, 11, 23, 35));
      expect(effectiveInfo(s1(), 'date_cast', day: day), '12/11/26');
      final h = sampleHubDetails(project: proj, day: day, s: s1());
      expect(h['times']['cast'], '2026-12-11T23:35:00.000');
      expect((h['test_info'] as Map)['date_cast'], '12/11/26');
      expect(sampleReviewDetails(project: proj, day: day, s: s1())['times']['Specimens cast'], '11:35 PM');
    });

    test('sample 3 (cast never stamped): cast date blank everywhere', () {
      expect(effectiveInfo(s3(), 'date_cast', day: day), '12/12/26'); // +22 (Chris OK, Dec 23): Date cast from the Sampled date
      final h = sampleHubDetails(project: proj, day: day, s: s3());
      expect(h['times']['cast'], isNull);
      expect(sampleReviewDetails(project: proj, day: day, s: s3())['times']['Specimens cast'], '');
    });

    test('a normal cast a few minutes after sampling is left exactly as stamped', () {
      final s = FieldSample(id: 'n', number: 2)
        ..times[TruckTime.sampled] = DateTime(2026, 12, 12, 0, 5)
        ..times[TruckTime.cast] = DateTime(2026, 12, 12, 0, 14, 7);
      expect(effectiveCastAt(s), DateTime(2026, 12, 12, 0, 14, 7));
      final b = FieldSample(id: 'b', number: 4)
        ..times[TruckTime.sampled] = DateTime(2026, 12, 11, 23, 58)
        ..times[TruckTime.cast] = DateTime(2026, 12, 12, 0, 6);
      expect(effectiveCastAt(b), DateTime(2026, 12, 12, 0, 6), reason: 'a real cast just after midnight stays on 12/12');
    });

    test('cast typed with the date box one day early is moved forward too', () {
      final s = FieldSample(id: 'e', number: 5)
        ..times[TruckTime.sampled] = DateTime(2026, 12, 12, 0, 20)
        ..times[TruckTime.cast] = DateTime(2026, 12, 11, 0, 30);
      expect(effectiveCastAt(s), DateTime(2026, 12, 12, 0, 30));
    });
    test('the pickup made from the day carries the same cast times (S1 12/11 11:35 PM, S3 blank)', () async {
      final pickups = PickupStore(documentsDir: Directory.systemTemp.createTempSync('crete16pk'));
      await pickups.load();
      final d = FieldDay(id: 'd11', date: DateTime(2026, 12, 11));
      final a = s1(), b = s3();
      d.samples.addAll([a, b]);
      final pk = await pickupFromDay(pickups, proj, d, [a, b]);
      expect(pk.samples[0].castAt, DateTime(2026, 12, 11, 23, 35));
      expect(pk.samples[1].castAt, isNull);
    });
  });
}
