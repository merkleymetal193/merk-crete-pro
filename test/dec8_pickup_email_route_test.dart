import "dart:io";


import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/pickup/models.dart' as pkm;
import 'package:merk_field/pickup/pickup_screen.dart' as pk;
import 'package:merk_field/pickup/share_out.dart';
import 'package:merk_field/pickup/store.dart';
import 'package:merk_field/screens/route_screen.dart';
import 'package:merk_field/wiring.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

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
  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUpAll(_fonts);

  late List<String> calls;
  late List<PickupAttachment> nativeAttachments;
  late ShareParams? shared;
  late Uri? mailto;
  final savedNative = pickupNativeEmail;
  final savedShare = pickupShareSheet;
  final savedLaunch = pickupLaunchUrl;

  setUp(() {
    calls = [];
    nativeAttachments = [];
    shared = null;
    mailto = null;
  });
  tearDown(() {
    pickupNativeEmail = savedNative;
    pickupShareSheet = savedShare;
    pickupLaunchUrl = savedLaunch;
  });

  Future<({PickupStore pickups, pkm.Pickup p, Directory docs, dynamic store})> setup({bool withPhoto = true}) async {
    final docs = Directory.systemTemp.createTempSync('dec8email');
    PickupStore.debugDocumentsDir = docs;
    final store = testStore(hub: FakeHub(), docs: docs);
    final pickups = PickupStore(documentsDir: docs);
    await pickups.load();
    final proj = await pickups.addProject(name: 'Prado', number: '');
    final p = await pickups.addPickup(proj);
    p
      ..jobSite = 'Prado Dam'
      ..workOrder = 'WO3-26-03715'
      ..lat = 33.889466
      ..lon = -117.628406
      ..photos.addAll([if (withPhoto) pkm.PickupPhoto(id: 'ph1', bytes: [1, 2, 3, 4, 5], name: 'cooler.jpg')]);
    await pickups.updatePickup(p);
    wirePickups(store, pickups, routePage: (p, proj) => RouteScreen(store: store, pickup: p, project: proj, showTiles: false, documentsDir: docs), docs: docs);
    File('${docs.path}/route_${p.id}.png').writeAsBytesSync([137, 80, 78, 71, 9, 9, 9]);
    return (pickups: pickups, p: p, docs: docs, store: store);
  }

  /// Calls emailPickup from a real button tap; returns what it returned.
  Future<bool> tapEmail(WidgetTester tester, PickupStore pickups, pkm.Pickup p) async {
    bool? opened;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              opened = await emailPickup(context: context, pickup: p, project: pickups.projectById(p.projectId)!, dispatchEmail: 'dispatch@example.com');
            },
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    for (var i = 0; i < 20 && opened == null; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    return opened!;
  }

  group('Pickup Email: native mail form, then share sheet, then mailto', () {
    testWidgets('native mail form available: used with map, route and photo; no share, no mailto', (tester) async {
      final s = await setup();
      pickupNativeEmail = ({required recipient, required subject, required body, required attachments}) async {
        calls.add('native:$recipient');
        nativeAttachments = attachments;
        return true;
      };
      pickupShareSheet = (params) async => calls.add('share');
      pickupLaunchUrl = (uri) async {
        calls.add('mailto');
        return true;
      };
      final opened = await tapEmail(tester, s.pickups, s.p);
      expect(opened, isTrue);
      expect(calls, ['native:dispatch@example.com']);
      expect(nativeAttachments.map((a) => a.name).toList(), ['pickup-map.png', 'pickup-route.png', 'cooler.jpg'], reason: '1.0.0+13: this route file is not a readable picture, so it goes on its own');
      expect(find.textContaining('Use Share if you also need'), findsNothing);
    });

    testWidgets('native mail form not available: share sheet with the same pictures', (tester) async {
      final s = await setup();
      pickupNativeEmail = ({required recipient, required subject, required body, required attachments}) async {
        calls.add('native');
        return false;
      };
      pickupShareSheet = (params) async {
        calls.add('share');
        shared = params;
      };
      pickupLaunchUrl = (uri) async {
        calls.add('mailto');
        return true;
      };
      final opened = await tapEmail(tester, s.pickups, s.p);
      expect(opened, isTrue);
      expect(calls, ['native', 'share']);
      expect(shared!.files!.length, 3);
      expect(shared!.subject, contains('Specimen Pickup Request'));
      expect(shared!.text, contains('SPECIMEN PICKUP REQUEST'));
    });

    testWidgets('native and share both fail: text-only mailto last', (tester) async {
      final s = await setup();
      pickupNativeEmail = ({required recipient, required subject, required body, required attachments}) async {
        calls.add('native');
        return false;
      };
      pickupShareSheet = (params) async {
        calls.add('share');
        throw Exception('no share');
      };
      pickupLaunchUrl = (uri) async {
        calls.add('mailto');
        mailto = uri;
        return true;
      };
      final opened = await tapEmail(tester, s.pickups, s.p);
      expect(opened, isTrue);
      expect(calls, ['native', 'share', 'mailto']);
      expect(mailto!.scheme, 'mailto');
    });
  });

  Future<void> drawTrace(WidgetTester tester) async {
    final mapBox = tester.getRect(find.byKey(const ValueKey('trace-map')));
    final g = await tester.startGesture(mapBox.bottomLeft + const Offset(14, -22));
    for (var i = 1; i <= 24; i++) {
      await g.moveTo(mapBox.bottomLeft + Offset(14 + i * (mapBox.width - 50) / 24, -22 - i * 3.0 - (i.isOdd ? 6 : 0)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await tester.pump();
  }

  Future<void> scrollTo(WidgetTester tester, Finder f) async {
    for (var i = 0; i < 20 && f.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -300));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
  }

  group('Traced route shows on the pickup screen after drawing and goes into Email', () {
    for (final clean in [false, true]) {
      testWidgets(clean ? 'drawn then Clean up line' : 'drawn, no Clean up line', (tester) async {
        final s = await setup(withPhoto: false);
        File('${s.docs.path}/route_${s.p.id}.png').deleteSync();
        await tester.pumpWidget(MaterialApp(home: pk.PickupScreen(store: s.pickups, pickupId: s.p.id)));
        await tester.pumpAndSettle();
        final tr = find.byKey(const ValueKey('trace-route'));
        await scrollTo(tester, tr);
        expect(find.byKey(const ValueKey('pickup-route-picture')), findsNothing);
        await tester.tap(tr);
        await tester.pumpAndSettle();
        await drawTrace(tester);
        if (clean) {
          await tester.tap(find.byKey(const ValueKey('clean-line')));
          await tester.pumpAndSettle();
        }
        await tester.binding.handlePopRoute();
        await tester.pump();
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.pumpAndSettle();
        await tester.pump();
        for (var i = 0; i < 20 && !File('${s.docs.path}/route_${s.p.id}.png').existsSync(); i++) {
          await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pumpAndSettle();
        expect(File('${s.docs.path}/route_${s.p.id}.png').existsSync(), isTrue, reason: 'route picture saved on leaving');
        expect((s.store.pickupRoutes[s.p.id] as List?)?.length ?? 0, greaterThanOrEqualTo(2));
        await scrollTo(tester, tr);
        expect(find.byKey(const ValueKey('pickup-route-picture')), findsOneWidget);
        // Always compared (golden kept in test/goldens/, nothing written to /workspace).
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/pickup_screen_after_route_${clean ? 'cleaned' : 'drawn'}.png'));

        var got = <PickupAttachment>[];
        pickupNativeEmail = ({required recipient, required subject, required body, required attachments}) async {
          got = attachments;
          return true;
        };
        await tapEmail(tester, s.pickups, s.p);
        // 1.0.0+13: the route is inside the one combined map picture.
        expect(got.map((a) => a.name), contains('pickup-map.png'));
        expect(got.map((a) => a.name), isNot(contains('pickup-route.png')));
      });
    }
  });
}
