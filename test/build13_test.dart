// 1.0.0+13 (Chris approved, Dec 13): send linking (see r4/r5/uniform_dec10),
// Waiting on project, lowest open sample number, combined pickup map picture,
// precise location on iPhone. Fake hub only, never the real hub.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/hooks.dart';
import 'package:merk_field/pickup/models.dart' as pm;
import 'package:merk_field/pickup/pickup_map.dart';
import 'package:merk_field/pickup/precise_location.dart';
import 'package:merk_field/pickup/share_out.dart';
import 'package:merk_field/screens/day_screen.dart';
import 'package:merk_field/screens/projects_screen.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_tiles.dart';
import 'support.dart';

/// Pictures for review are written only when MERK_SHOTS_OUT is set.
String? get _shotsOut => Platform.environment['MERK_SHOTS_OUT'];

Future<FieldSample> _sample(FieldStore store, FieldDay d, String truck) async {
  final s = await store.addSample(d);
  s.truck = truck;
  await store.changed();
  return s;
}

class _FakeGeo extends GeolocatorPlatform {
  _FakeGeo(this.accuracy);
  LocationAccuracyStatus accuracy;
  final calls = <String>[];
  @override
  Future<LocationAccuracyStatus> getLocationAccuracy() async {
    calls.add('accuracy');
    return accuracy;
  }

  @override
  Future<LocationAccuracyStatus> requestTemporaryFullAccuracy({required String purposeKey}) async {
    calls.add('full:$purposeKey');
    return LocationAccuracyStatus.precise;
  }
}

Future<Uint8List> _png(Color c, int w, int h) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = c);
  final img = await rec.endRecording().toImage(w, h);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

Future<void> _fonts() async {
  final inter = FontLoader('Inter');
  for (final w in [500, 600, 700]) {
    inter.addFont(rootBundle.load('assets/fonts/Inter-$w.ttf'));
  }
  await inter.load();
  final iconFile = File('/home/box/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (iconFile.existsSync()) {
    final icons = FontLoader('MaterialIcons');
    icons.addFont(Future.value(ByteData.sublistView(iconFile.readAsBytesSync())));
    await icons.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_fonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Fix 2: Waiting on project', () {
    Future<(FieldStore, FakeHub, FieldProject, FieldDay)> waiting() async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'Grand Ave night pour');
      final d = await store.addDay(p, date: DateTime(2026, 12, 11));
      return (store, hub, p, d);
    }

    test('no project number: samples, notes and the pickup queue; nothing goes to the hub', () async {
      final (store, hub, p, d) = await waiting();
      expect(waitingOnProject(p, d), isTrue);
      final s1 = await _sample(store, d, '21');
      final r1 = await store.sendSample(s1);
      expect(r1.queued, 1);
      expect(r1.error?.detail, waitingOnProjectDetail);
      expect(sendBanner(r1), waitingOnProjectMessage);
      await _sample(store, d, '22');
      d.notes = 'Night pour, east lane.';
      final r2 = await store.sendDay(d);
      expect(r2.queued, 2);
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'Pickup 1', dayId: d.id);
      final r3 = await store.sendPickup(pk, pm.Project(id: 'pp1', name: 'Grand Ave night pour'));
      expect(r3.queued, 1);
      expect(store.outbox.map((o) => o.kind).toSet(), {'sample', 'daynotes', 'pickup'});
      expect(store.outbox.every((o) => o.lastError == waitingOnProjectDetail), isTrue);
      expect(await store.retryOutbox(), 0, reason: 'still waiting');
      expect(hub.writes, isEmpty);
      expect(waitingProjectLine(store, p), 'Waiting on project · 12/11/26 · 2 samples');
    });

    test('project number typed in the Project box, matched in Master: the day links and the queue sends', () async {
      final (store, hub, p, d) = await waiting();
      final s = await _sample(store, d, '21');
      d.notes = 'n';
      await store.sendDay(d);
      await store.enterProjectNumber(p, d, number: '260347.3');
      expect(p.number, '260347.3');
      expect(waitingOnProject(p, d), isFalse);
      expect(waitingProjectLine(store, p), isNull);
      await store.fillDayFromMaster(p, d, workOrderId: 'wo-9', woNumber: 'WO3-26-03715', hubProjectId: 'hub-p');
      expect(await store.retryOutbox(), 2);
      expect(hub.count('concrete_sample'), 1);
      expect(hub.count('field_day_notes'), 1);
      expect(s.sentAt, isNotNull);
      expect(store.outbox, isEmpty);
    });

    test('Pick from Master in the Project box: number and link from the work order, the queue sends', () async {
      final (store, hub, p, d) = await waiting();
      await store.sendSample(await _sample(store, d, '21'));
      await store.enterProjectNumber(p, d, number: '26-0412', hubProjectId: 'hub-prado', workOrderId: 'wo-3715', woNumber: 'WO3-26-03715', contractor: 'Ortiz Concrete');
      expect(d.workOrderId, 'wo-3715');
      expect(d.woNumber, 'WO3-26-03715');
      expect(p.hubProjectId, 'hub-prado');
      expect(await store.retryOutbox(), 1);
      expect(hub.count('concrete_sample'), 1);
    });

    test('a project with a number is never Waiting on project (unchanged)', () async {
      final store = testStore();
      final p = await store.addProject(name: 'Diamond Bar', number: '23125.1');
      final d = await store.addDay(p, date: DateTime(2026, 12, 10));
      expect(waitingOnProject(p, d), isFalse);
      expect(waitingProjectLine(store, p), isNull);
    });

    testWidgets('screens: Projects row and the day Project box say Waiting on project', (tester) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final store = testStore(hub: FakeHub()..online = false);
      final p2 = await store.addProject(name: 'Diamond Bar', number: '23125.1');
      await store.addDay(p2, date: DateTime(2026, 12, 10), woNumber: 'WO3-26-03715');
      final p = await store.addProject(name: 'Grand Ave night pour');
      final d = await store.addDay(p, date: DateTime(2026, 12, 11));
      for (var i = 0; i < 3; i++) {
        final s = await store.addSample(d);
        s.truck = (20 + i).toString();
      }
      final key = GlobalKey();
      Future<void> shot(Widget home, String name) async {
        await tester.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(debugShowCheckedModeBanner: false, theme: merkTheme(), home: home)));
        await tester.pumpAndSettle();
        final out = _shotsOut;
        if (out == null) return;
        await tester.runAsync(() async {
          final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final img = await b.toImage(pixelRatio: 1);
          final data = await img.toByteData(format: ui.ImageByteFormat.png);
          Directory(out).createSync(recursive: true);
          File('$out/$name').writeAsBytesSync(data!.buffer.asUint8List());
        });
      }

      await shot(ProjectsScreen(store: store), 'crete13_waiting_on_project_list.png');
      expect(find.text('Waiting on project · 12/11/26 · 3 samples'), findsOneWidget);
      expect(find.text('23125.1'), findsOneWidget);
      await shot(DayScreen(store: store, day: d), 'crete13_waiting_on_project_day.png');
      expect(find.byKey(const ValueKey('day-edit-project')), findsOneWidget);
      expect(find.text('Waiting on project'), findsOneWidget);
      await tester.pumpWidget(MaterialApp(theme: merkTheme(), home: DayScreen(store: store, day: p2.days.single)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('day-edit-project')), findsNothing, reason: 'a day with a project number is unchanged');
    });
  });

  group('Fix 3: lowest open sample number', () {
    Future<(FieldStore, FieldDay)> day() async {
      final store = testStore();
      final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'W01-26-31540');
      return (store, d);
    }

    test('a new sample takes the lowest open number (1.0.0+14: a delete closes the gap, so it is max + 1)', () async {
      final (store, d) = await day();
      final s1 = await store.addSample(d);
      final s2 = await store.addSample(d);
      final s3 = await store.addSample(d);
      await store.deleteSample(d, s2);
      expect(s3.number, 2, reason: '1.0.0+14: the gap is closed');
      expect((await store.addSample(d)).number, 3);
      await store.deleteSample(d, s1);
      expect((await store.addSample(d)).number, 3);
      expect((await store.addSample(d)).number, 4);
    });

    test('restore: an unsent newer sample holding the number moves to the next open number', () async {
      final (store, d) = await day();
      await store.addSample(d);
      final s2 = await store.addSample(d);
      await store.addSample(d);
      await store.moveSampleToRecentlyDeleted(d, s2);
      final n = await store.addSample(d);
      expect(n.number, 3, reason: '1.0.0+14: the old 3 dropped to 2, so the new one is 3');
      await store.restoreSample(d, s2);
      expect(s2.number, 4, reason: '1.0.0+14: the restored sample takes the lowest open number');
      expect(n.number, 3, reason: '1.0.0+14: nothing else moves on restore');
      expect(effectiveInfo(n, 'field_sample_id', day: d), 'WO1-26-31540-C03');
    });

    test('restore: a newer sample already sent keeps its number; the restored one takes the next open number', () async {
      final (store, d) = await day();
      await store.addSample(d);
      final s2 = await store.addSample(d);
      await store.moveSampleToRecentlyDeleted(d, s2);
      final n = await store.addSample(d);
      n.truck = '31';
      expect((await store.sendSample(n)).error, isNull);
      await store.restoreSample(d, s2);
      expect(n.number, 2, reason: 'sent: keeps its number');
      expect(s2.number, 3);
    });

    test('a sent sample in Recently Deleted keeps its number taken (its Master rows are still there)', () async {
      final (store, d) = await day();
      await store.addSample(d);
      final s2 = await store.addSample(d);
      s2.truck = '22';
      await store.sendSample(s2);
      await store.moveSampleToRecentlyDeleted(d, s2);
      expect((await store.addSample(d)).number, 2, reason: '1.0.0+14: Recently Deleted no longer holds its number');
      await store.restoreSample(d, s2);
      expect(s2.number, 3, reason: '1.0.0+14: the lowest open number');
      expect(store.outbox.any((o) => o.kind == 'sample' && o.id == s2.id), isTrue, reason: 'in Master: sent again (same rows) with the new number');
    });

    test('a restored sample that was in Master and is renumbered is queued to send again', () async {
      final (store, d) = await day();
      final s1 = await store.addSample(d);
      s1.truck = '1';
      await store.sendSample(s1);
      d.samples.remove(s1);
      d.deletedSamples.add(s1..deletedAt = DateTime.now());
      // Clash from older data: a sent newer sample holds number 1.
      final n = FieldSample(id: 'n1', number: 1, truck: '9', sentAt: DateTime.now(), sentHash: 'x');
      d.samples.add(n);
      await store.restoreSample(d, s1);
      expect(n.number, 1);
      expect(s1.number, 2);
      expect(store.outbox.any((o) => o.kind == 'sample' && o.id == s1.id), isTrue);
    });

    test('never two live samples with the same Field sample ID', () async {
      final (store, d) = await day();
      final all = <FieldSample>[];
      for (var i = 0; i < 6; i++) {
        all.add(await store.addSample(d));
      }
      await store.moveSampleToRecentlyDeleted(d, all[1]);
      await store.moveSampleToRecentlyDeleted(d, all[3]);
      await store.addSample(d);
      await store.addSample(d);
      await store.restoreSample(d, all[1]);
      await store.restoreSample(d, all[3]);
      final ids = [for (final s in d.samples) effectiveInfo(s, 'field_sample_id', day: d)];
      expect(ids.toSet().length, ids.length);
    });
  });

  group('Fix 4: combined pickup map picture', () {
    tearDown(() {
      pickupHooks.mapImage = null;
      pickupHooks.routeImage = null;
    });
    final pickup = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'Pickup 1', lat: 34.0016, lon: -117.836, date: DateTime(2026, 12, 11, 14, 40));

    test('pin map snapshot on top, route below, in one picture', () async {
      final pin = await _png(const Color(0xFF6699CC), 600, 400);
      final route = await _png(const Color(0xFFCC6699), 600, 200);
      pickupHooks.mapImage = (_) async => pin;
      pickupHooks.routeImage = (_) async => route;
      final parts = await combinedPickupMapParts(pickup);
      expect(parts, isNotNull);
      expect(parts!.$2, isTrue, reason: 'route inside');
      final img = (await (await ui.instantiateImageCodec(parts.$1)).getNextFrame()).image;
      expect(img.width, 1200);
      expect(img.height, greaterThan(1120 * 400 / 600 + 1120 * 200 / 600));
      final files = await pickupAttachments(pickup);
      expect(files.map((f) => f.name).toList(), ['pickup-map.png'], reason: 'one combined picture; route not sent twice');
      final out = _shotsOut;
      if (out != null) {
        Directory(out).createSync(recursive: true);
        File('$out/crete13_combined_map_layout.png').writeAsBytesSync(parts.$1);
      }
    });

    test('no snapshot saved: the drawn card is the fallback on top', () async {
      final parts = await combinedPickupMapParts(pickup);
      expect(parts, isNotNull);
      expect(parts!.$2, isFalse);
    });

    test('no location: no map picture', () async {
      expect(await combinedPickupMap(pm.Pickup(id: 'x', projectId: 'pp1', title: 'T')), isNull);
    });

    test('hub: map_image is the combined picture', () async {
      pickupHooks.mapImage = (_) async => _png(const Color(0xFF6699CC), 600, 400);
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final r = await store.sendPickup(pickup, pm.Project(id: 'pp1', name: 'Diamond Bar'));
      expect(r.error, isNull);
      expect(hub.files, contains('crete-pro-pickup-pk1-map.png'));
      expect(hub.rows['pickup_request|pickup-pk1']!.details['map_image'], 'co/proj-1/crete-pro-pickup-pk1-map.png');
    });

    testWidgets('PickupMapTile: setting the pin takes a snapshot once the tiles are done', (tester) async {
      FakeTiles.info = await tester.runAsync(FakeTiles.makeTileInfo);
      final got = <Uint8List>[];
      final tiles = FakeTiles();
      Widget map(double? lat, double? lon) => MaterialApp(
            home: Scaffold(body: PickupMapTile(lat: lat, lon: lon, onPinMoved: (_, _) {}, onSnapshot: got.add, tileProvider: tiles)),
          );
      await tester.pumpWidget(map(null, null));
      await tester.pump();
      expect(got, isEmpty, reason: 'no pin, no snapshot');
      await tester.pumpWidget(map(34.0016, -117.836));
      for (var i = 0; i < 30 && got.isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(got, isNotEmpty);
    });
  });

  group('Fix 5: precise location on iPhone', () {
    late GeolocatorPlatform before;
    setUp(() => before = GeolocatorPlatform.instance);
    tearDown(() {
      GeolocatorPlatform.instance = before;
      debugDefaultTargetPlatformOverride = null;
    });

    test('iPhone on approximate location: asks for temporary full accuracy with TestLocation', () async {
      final geo = _FakeGeo(LocationAccuracyStatus.reduced);
      GeolocatorPlatform.instance = geo;
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await requestPreciseLocation();
      expect(geo.calls, ['accuracy', 'full:TestLocation']);
    });

    test('iPhone already precise: nothing asked', () async {
      final geo = _FakeGeo(LocationAccuracyStatus.precise);
      GeolocatorPlatform.instance = geo;
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await requestPreciseLocation();
      expect(geo.calls, ['accuracy']);
    });

    test('Android: unchanged (fine location already)', () async {
      final geo = _FakeGeo(LocationAccuracyStatus.reduced);
      GeolocatorPlatform.instance = geo;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await requestPreciseLocation();
      expect(geo.calls, isEmpty);
    });
  });
}
