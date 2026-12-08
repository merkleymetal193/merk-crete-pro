import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/pickup/hooks.dart';
import 'package:merk_field/pickup/models.dart' as pkm;
import 'package:merk_field/pickup/store.dart';
import 'package:merk_field/pickup/from_day.dart';
import 'package:merk_field/wiring.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Pickup Request: photo, map picture and route reach the hub the same from the Pickup screen and from a day', () {
    Future<void> check({required bool fromDay, required bool traced}) async {
      final docs = Directory.systemTemp.createTempSync('dec7pickup');
      final hub = FakeHub();
      final store = testStore(hub: hub, docs: docs);
      final seed = await seedStoryboard(store);
      final pickups = PickupStore(documentsDir: docs);
      await pickups.load();
      wirePickups(store, pickups, docs: docs);
      final photo = Uint8List.fromList([1, 2, 3, 4, 5]);
      late pkm.Pickup p;
      if (fromDay) {
        p = await pickupFromDay(pickups, seed.project, seed.day, [seed.s3]);
      } else {
        final proj = await pickups.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
        p = await pickups.addPickup(proj);
        p.workOrder = 'W01-26-31540';
      }
      p
        ..lat = 33.889466
        ..lon = -117.628406
        ..photos.add(pkm.PickupPhoto(id: 'ph1', bytes: photo, name: 'cooler.jpg'));
      await pickups.updatePickup(p);
      if (traced) {
        await File('${docs.path}/route_${p.id}.png').writeAsBytes([9, 9, 9]);
        store.pickupRoutes[p.id] = [
          [33.1, -117.1],
          [33.2, -117.2],
        ];
      }
      final proj = pickups.projectById(p.projectId)!;
      final r = await store.sendPickup(p, proj, emailed: true);
      expect(r.sent, 1);
      final d = hub.rows['pickup_request|pickup-${p.id}']!.details;
      final id = p.id;
      expect(hub.files, contains('crete-pro-pickup-$id-photo-1.jpg'));
      expect(hub.files, contains('crete-pro-pickup-$id-map.png'));
      final photos = d['photos'] as List;
      expect((photos.single as Map)['hub_path'], 'co/proj-1/crete-pro-pickup-$id-photo-1.jpg');
      expect((photos.single as Map)['path'], isNotEmpty, reason: 'the phone path is still kept');
      expect(d['map_image'], 'co/proj-1/crete-pro-pickup-$id-map.png');
      expect(d['lat'], 33.889466);
      if (traced) {
        expect(hub.files, contains('crete-pro-pickup-$id-route.png'));
        expect(d['route_image'], 'co/proj-1/crete-pro-pickup-$id-route.png');
        expect((d['route'] as List).length, 2);
      } else {
        expect(d.containsKey('route_image'), isFalse);
      }
      // Sending again updates the same row and the same files.
      final files = hub.files.length;
      await store.sendPickup(p, proj, emailed: true);
      expect(hub.count('pickup_request'), 1);
      expect(hub.files.length, greaterThanOrEqualTo(files));
    }

    testWidgets('from the Pickup screen (no route traced)', (tester) async {
      await tester.runAsync(() => check(fromDay: false, traced: false));
    });
    testWidgets('from a day (no route traced)', (tester) async {
      await tester.runAsync(() => check(fromDay: true, traced: false));
    });
    testWidgets('from the Pickup screen (route traced)', (tester) async {
      await tester.runAsync(() => check(fromDay: false, traced: true));
    });
    testWidgets('from a day (route traced)', (tester) async {
      await tester.runAsync(() => check(fromDay: true, traced: true));
    });

    testWidgets('no signal while uploading: the request is queued, not half sent', (tester) async {
      await tester.runAsync(() async {
        final docs = Directory.systemTemp.createTempSync('dec7pickup2');
        final hub = FakeHub();
        final store = testStore(hub: hub, docs: docs);
        final seed = await seedStoryboard(store);
        final pickups = PickupStore(documentsDir: docs);
        await pickups.load();
        wirePickups(store, pickups, docs: docs);
        final p = await pickupFromDay(pickups, seed.project, seed.day, [seed.s3]);
        p.photos.add(pkm.PickupPhoto(id: 'ph1', bytes: [1, 2, 3], name: 'a.jpg'));
        await pickups.updatePickup(p);
        hub.online = false;
        final r = await store.sendPickup(p, pickups.projectById(p.projectId)!, emailed: true);
        expect(r.queued, 1);
        expect(hub.count('pickup_request'), 0);
        hub.online = true;
        await store.retryOutbox();
        expect(hub.count('pickup_request'), 1);
        expect(hub.files, contains('crete-pro-pickup-${p.id}-photo-1.jpg'));
      });
    });

    test('a pickup with no photo and no pin sends exactly as before (no picture keys added)', () async {
      final docs = Directory.systemTemp.createTempSync('dec7pickup3');
      final hub = FakeHub();
      final store = testStore(hub: hub, docs: docs);
      final seed = await seedStoryboard(store);
      final pickups = PickupStore(documentsDir: docs);
      await pickups.load();
      wirePickups(store, pickups, docs: docs);
      final p = await pickupFromDay(pickups, seed.project, seed.day, [seed.s3]);
      await store.sendPickup(p, pickups.projectById(p.projectId)!, emailed: true);
      final d = hub.rows['pickup_request|pickup-${p.id}']!.details;
      expect(d.containsKey('map_image'), isFalse);
      expect(d.containsKey('route_image'), isFalse);
      expect(hub.files, isEmpty);
      expect(pickupHooks.routeImage, isNotNull);
    });
  
    testWidgets('photo only on disk (after an app restart), from a day', (tester) async {
      await tester.runAsync(() async {
        final docs = Directory.systemTemp.createTempSync('dec7pickup4');
        final hub = FakeHub();
        final store = testStore(hub: hub, docs: docs);
        final seed = await seedStoryboard(store);
        final pickups = PickupStore(documentsDir: docs);
        await pickups.load();
        wirePickups(store, pickups, docs: docs);
        final p = await pickupFromDay(pickups, seed.project, seed.day, [seed.s3]);
        p.photos.add(pkm.PickupPhoto(id: 'ph9', bytes: [7, 7, 7], name: 'a.jpg'));
        await pickups.updatePickup(p);
        final ph = p.photos.single;
        expect(ph.relativePath, isNotNull);
        ph.bytes = null; // as after a restart before the store reloads the file
        await store.sendPickup(p, pickups.projectById(p.projectId)!, emailed: true);
        expect(hub.files, contains('crete-pro-pickup-${p.id}-photo-1.jpg'));
        final d = hub.rows['pickup_request|pickup-${p.id}']!.details;
        expect(((d['photos'] as List).single as Map)['hub_path'], isNotNull);
      });
    });
});
}
