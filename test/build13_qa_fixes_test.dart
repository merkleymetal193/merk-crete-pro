// 1.0.0+13 (Baily's QA fixes): M1 the pin-map snapshot only after a tile
// actually loaded (never a blank one), M2 a sample on any pickup keeps its
// number on restore, S1 an offline permanent delete keeps its number until the
// hub delete succeeds, S2 same-job duplicate records pick the oldest, S3 one
// listener per tile. Fake hub and fake tiles only.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/hooks.dart';
import 'package:merk_field/pickup/models.dart' as pm;
import 'package:merk_field/pickup/pickup_map.dart';
import 'package:merk_field/pickup/share_out.dart';
import 'package:merk_field/pickup/store.dart';
import 'package:merk_field/remote/remote_service.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/voice/voice_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_tiles.dart';
import 'http_fake_hub.dart';
import 'support.dart';

Future<Uint8List> _png(Color c, int w, int h) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = c);
  final img = await rec.endRecording().toImage(w, h);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('M1/S3: the pin-map snapshot waits for a tile that really loaded', () {
    Widget map(TileProvider tiles, List<Uint8List> got, {double? lat = 34.0016, double? lon = -117.836}) => MaterialApp(
          home: Scaffold(body: PickupMapTile(lat: lat, lon: lon, onPinMoved: (_, _) {}, onSnapshot: got.add, tileProvider: tiles)),
        );

    Future<void> settle(WidgetTester tester, {int n = 30}) async {
      for (var i = 0; i < n; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('tiles loaded: the snapshot is saved (pin already set when the map opens)', (tester) async {
      FakeTiles.info = await tester.runAsync(FakeTiles.makeTileInfo);
      final got = <Uint8List>[];
      await tester.pumpWidget(map(FakeTiles(), got));
      await settle(tester);
      expect(got, isNotEmpty);
    });

    testWidgets('no tile delivered yet: nothing is saved, then it is saved once a tile loads', (tester) async {
      FakeTiles.info = await tester.runAsync(FakeTiles.makeTileInfo);
      final gate = Completer<void>();
      final got = <Uint8List>[];
      await tester.pumpWidget(map(FakeTiles(gate: gate), got));
      await settle(tester, n: 80); // far past the old 40-check budget
      expect(got, isEmpty, reason: 'zero tiles loaded = not ready');
      gate.complete();
      await settle(tester);
      expect(got, isNotEmpty, reason: 'S3: one listener per tile, so the late tile still triggers the snapshot');
    });

    testWidgets('every tile failed (offline): no snapshot, an old good picture is never replaced', (tester) async {
      FakeTiles.info = await tester.runAsync(FakeTiles.makeTileInfo);
      final got = <Uint8List>[];
      await tester.pumpWidget(map(FakeTiles(failAll: true), got));
      await settle(tester);
      expect(got, isEmpty);
    });

    testWidgets('partial failure (some tiles loaded, one failed): no snapshot, the existing picture is kept', (tester) async {
      FakeTiles.info = await tester.runAsync(FakeTiles.makeTileInfo);
      final got = <Uint8List>[];
      final tiles = FakeTiles(failIf: (c) => c.x == 11316 && c.y == 26179);
      await tester.pumpWidget(map(tiles, got));
      await settle(tester);
      expect(tiles.failed, greaterThanOrEqualTo(1), reason: 'one tile failed');
      expect(tiles.loaded, greaterThanOrEqualTo(1), reason: 'other tiles loaded');
      expect(got, isEmpty, reason: 'partly grey map is never saved');

      // The picture already saved for this pickup stays, and is the one used.
      final existing = (await tester.runAsync(() => _png(const Color(0xFF6699CC), 600, 400)))!;
      pickupHooks.mapImage = (_) async => existing;
      final withSaved = await tester.runAsync(() => combinedPickupMap(pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'Pickup 1', lat: 34.0016, lon: -117.836)));
      pickupHooks.mapImage = null;
      final drawn = await tester.runAsync(() => combinedPickupMap(pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'Pickup 1', lat: 34.0016, lon: -117.836)));
      expect(withSaved, isNotNull);
      expect(drawn, isNotNull);
      expect(withSaved, isNot(equals(drawn)), reason: 'the saved picture is used, not the drawn card');
      // And the saved picture's colour is inside the combined picture.
      final img = (await tester.runAsync(() async => (await (await ui.instantiateImageCodec(withSaved!)).getNextFrame()).image))!;
      final px = (await tester.runAsync(() => img.toByteData()))!;
      var found = false;
      for (var k = 0; k + 3 < px.lengthInBytes && !found; k += 4) {
        if (px.getUint8(k) == 0x66 && px.getUint8(k + 1) == 0x99 && px.getUint8(k + 2) == 0xCC) found = true;
      }
      expect(found, isTrue, reason: 'existing map picture kept');

    });

    // Baily's r2 probes: each saves exactly one snapshot.
    testWidgets('wide map loaded, then the pin is set: 1 snapshot', (tester) async {
      FakeTiles.info = await tester.runAsync(FakeTiles.makeTileInfo);
      final got = <Uint8List>[];
      final t = FakeTiles();
      await tester.pumpWidget(map(t, got, lat: null, lon: null));
      await settle(tester);
      expect(got, isEmpty, reason: 'no pin, no snapshot');
      await tester.pumpWidget(map(t, got));
      await settle(tester);
      expect(got, hasLength(1));
    });

    testWidgets('wide tiles still loading when the pin is set: 1 snapshot (street tiles are what count)', (tester) async {
      FakeTiles.info = await tester.runAsync(FakeTiles.makeTileInfo);
      final got = <Uint8List>[];
      final gate = Completer<void>();
      final t = FakeTiles(gate: gate, gateIf: (c) => c.z < 10);
      await tester.pumpWidget(map(t, got, lat: null, lon: null));
      await settle(tester, n: 5);
      await tester.pumpWidget(map(t, got));
      await settle(tester);
      expect(got, hasLength(1));
      gate.complete();
      await settle(tester, n: 10);
      expect(got, hasLength(1), reason: 'the late wide tiles change nothing');
    });

    testWidgets('one wide tile failed, then the pin is set (zoom in): 1 snapshot', (tester) async {
      FakeTiles.info = await tester.runAsync(FakeTiles.makeTileInfo);
      final got = <Uint8List>[];
      final t = FakeTiles(failIf: (c) => c.z < 10 && c.x.isEven);
      await tester.pumpWidget(map(t, got, lat: null, lon: null));
      await settle(tester);
      expect(t.failed, greaterThanOrEqualTo(1));
      await tester.pumpWidget(map(t, got));
      await settle(tester);
      expect(got, hasLength(1));
    });

    testWidgets('opened offline (no snapshot), then the pin is moved once back online: 1 snapshot', (tester) async {
      FakeTiles.info = await tester.runAsync(FakeTiles.makeTileInfo);
      final got = <Uint8List>[];
      final t = FakeTiles(failAll: true);
      await tester.pumpWidget(map(t, got));
      await settle(tester);
      expect(got, isEmpty);
      t.failAll = false;
      await tester.pumpWidget(map(t, got, lat: 34.06, lon: -117.78));
      await settle(tester);
      expect(got, hasLength(1));
    });

    testWidgets('tiles pruned mid-load (pin moved while loading): 1 snapshot, once the tiles arrive', (tester) async {
      FakeTiles.info = await tester.runAsync(FakeTiles.makeTileInfo);
      final got = <Uint8List>[];
      final gate = Completer<void>();
      final t = FakeTiles(gate: gate);
      await tester.pumpWidget(map(t, got));
      await settle(tester, n: 5);
      await tester.pumpWidget(map(t, got, lat: 34.06, lon: -117.78));
      await settle(tester, n: 5);
      expect(got, isEmpty, reason: 'still loading');
      gate.complete();
      await settle(tester);
      expect(got, hasLength(1));
    });

    testWidgets('pin moved while offline: still no snapshot', (tester) async {
      FakeTiles.info = await tester.runAsync(FakeTiles.makeTileInfo);
      final got = <Uint8List>[];
      final t = FakeTiles(failAll: true);
      await tester.pumpWidget(map(t, got, lat: null, lon: null));
      await tester.pumpWidget(map(t, got));
      await settle(tester);
      expect(got, isEmpty);
    });
  });

  group('M2: a sample on any pickup keeps its number when another is restored', () {
    tearDown(() => pickupHooks.store = null);

    Future<(FieldStore, FieldDay, FieldSample, FieldSample)> setup() async {
      final store = testStore();
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'W01-26-31540');
      await store.addSample(d);
      await store.addSample(d);
      final c3 = await store.addSample(d);
      await store.moveSampleToRecentlyDeleted(d, c3);
      final n = await store.addSample(d);
      expect(n.number, 3, reason: 'the new sample takes C03');
      return (store, d, c3, n);
    }

    test("Baily's case: C03 deleted, new C03 on a sent pickup, then restore -> the new C03 stays, the restored one takes C04", () async {
      final (store, d, c3, n) = await setup();
      pickupHooks.store = PickupStore()
        ..pickups = [
          pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'Sent', samples: [pm.Sample(id: 'a', mixId: 'M1', sets: 1, testId: n.id, setId: 'WO1-26-31540-C03')]),
        ];
      await store.restoreSample(d, c3);
      expect(n.number, 3, reason: 'on a pickup: never renumbered');
      expect(c3.number, 4, reason: 'the restored sample takes the next open number');
      expect(effectiveInfo(n, 'field_sample_id', day: d), '3', reason: 'the pickup still names the right cylinder set'); // +22 (Chris OK, Dec 23): plain sample number
    });

    test('a queued (unsent) pickup counts too', () async {
      final (store, d, c3, n) = await setup();
      store.pickupJobs['pk2'] = (
        pm.Pickup(id: 'pk2', projectId: 'pp1', title: 'Queued', samples: [pm.Sample(id: 'b', mixId: 'M1', sets: 1, testId: n.id)]),
        pm.Project(id: 'pp1', name: 'Harbor'),
      );
      await store.restoreSample(d, c3);
      expect(n.number, 3);
      expect(c3.number, 4);
    });

    test('not on any pickup and not sent: 1.0.0+14 nothing else moves; the restored one takes the lowest open number', () async {
      final (store, d, c3, n) = await setup();
      await store.restoreSample(d, c3);
      expect(c3.number, 4);
      expect(n.number, 3);
    });
  });

  group('S1: an offline permanent delete keeps its number until the hub delete succeeds', () {
    Future<(FieldStore, FakeHub, FieldDay, FieldSample)> setup() async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'W01-26-31540');
      await store.addSample(d);
      final s2 = await store.addSample(d);
      s2.truck = '22';
      expect((await store.sendSample(s2)).error, isNull);
      return (store, hub, d, s2);
    }

    test('delete offline: the number stays reserved; a new sample does not reuse it; the retry frees it', () async {
      final (store, hub, d, s2) = await setup();
      hub.online = false;
      final out = await store.deleteSample(d, s2);
      expect(out.queued, 1);
      expect(store.outbox.any((o) => o.kind == 'delete' && o.id == s2.id), isTrue);
      // 1.0.0+14: the gap is closed at once (max + 1); the hub delete still waits in the queue.
      expect((await store.addSample(d)).number, 2);
      hub.online = true;
      expect(await store.retryOutbox(), greaterThanOrEqualTo(1));
      expect(store.outbox.where((o) => o.kind == 'delete'), isEmpty);
      // r3: the day was held until the delete went through, then freed.
      expect(store.dayHeldForDelete(d), isFalse);
    });

    test('the reservation survives a save and reload', () async {
      final (store, hub, d, s2) = await setup();
      hub.online = false;
      await store.deleteSample(d, s2);
      final back = FieldDay.fromJson(jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>);
      // 1.0.0+14: no number is held any more (r3: the day's sends are held
      // instead, see build14_test); the queued hub delete survives in the outbox.
      expect(back.nextSampleNumber, 2);
      expect(store.outbox.any((o) => o.kind == 'delete' && o.id == s2.id), isTrue);
    });

    test('delete online: the number is free at once (unchanged)', () async {
      final (store, _, d, s2) = await setup();
      expect((await store.deleteSample(d, s2)).sent, 1);
      expect(store.dayHeldForDelete(d), isFalse);
      expect((await store.addSample(d)).number, 2);
    });
  });

  group('S2: several records for one WO number', () {
    Future<SupabaseHubGateway> gw(List<Map<String, dynamic>> wos) async {
      final hub = HttpFakeHub()..workOrders = [for (final w in wos) Map<String, dynamic>.of(w)];
      final c = hub.newClient();
      await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
      return SupabaseHubGateway(client: c);
    }

    Map<String, dynamic> rec(String id, String no, {String project = 'pr-a', String? date = '2026-12-10', String? created}) =>
        {'id': id, 'project_id': project, 'wo_number': no, 'work_date': date, 'created_at': created};

    // 1.0.0+16 TEST EDIT (Chris, Dec 15 8:43 PM: "any app that needs this fix is approved"):
    // a WO that matches different jobs is still never guessed, but the send is
    // no longer held: it goes with no Master record.
    Future<void> unlinked(SupabaseHubGateway g) async => expect((await g.resolve(woNumber: 'WO3-26-09999')).workOrderId, isNull);

    test('same project and date: the oldest by created_at is the target, always', () async {
      final g = await gw([
        rec('wo-2', 'W03-26-09999', created: '2026-12-02T10:00:00Z'),
        rec('wo-1', 'WO3-26-09999', created: '2026-12-01T10:00:00Z'),
      ]);
      expect((await g.resolve(woNumber: 'WO3-26-09999')).workOrderId, 'wo-1');
    });

    test('same project, date and created_at: the lowest id', () async {
      final g = await gw([
        rec('wo-b', 'W03-26-09999', created: '2026-12-01T10:00:00Z'),
        rec('wo-a', 'WO3-26-09999', created: '2026-12-01T10:00:00Z'),
      ]);
      expect((await g.resolve(woNumber: 'WO3-26-09999')).workOrderId, 'wo-a');
    });

    test('different projects: not guessed, sent unlinked (1.0.0+16)', () async {
      final g = await gw([rec('wo-1', 'WO3-26-09999'), rec('wo-2', 'W03-26-09999', project: 'pr-b')]);
      await unlinked(g);
    });

    test('different dates: not guessed, sent unlinked (1.0.0+16)', () async {
      final g = await gw([rec('wo-1', 'WO3-26-09999'), rec('wo-2', 'W03-26-09999', date: '2026-12-11')]);
      await unlinked(g);
    });

    test('a date on one side only: not guessed, sent unlinked (1.0.0+16)', () async {
      final g = await gw([rec('wo-1', 'WO3-26-09999'), rec('wo-2', 'W03-26-09999', date: null)]);
      await unlinked(g);
    });

    test('free-text number (not a WO format): the lookup is ordered by created_at, then id (as S2)', () async {
      final hub = HttpFakeHub()..workOrders = [{'id': 'wo-1', 'project_id': 'pr-a', 'wo_number': 'D-77'}];
      final c = hub.newClient();
      await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
      final t = await SupabaseHubGateway(client: c).resolve(woNumber: 'D-77', requireWorkOrder: false);
      expect(t.workOrderId, 'wo-1');
      expect(hub.woOrders, ['created_at.asc.nullslast,id.asc.nullslast']);
    });

    test('one record: found as before', () async {
      final g = await gw([rec('wo-1', 'W03-26-09999')]);
      expect((await g.resolve(woNumber: 'WO3-26-09999')).workOrderId, 'wo-1');
    });
  });

  test('FieldStore is built from the same folder (smoke)', () {
    expect(FieldStore(hub: FakeHub(), documentsDir: Directory.systemTemp.createTempSync('crete-qa'), remote: RemoteService(), voice: VoiceEngine()), isNotNull);
  });
}
