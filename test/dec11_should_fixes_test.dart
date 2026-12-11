import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/pickup/models.dart' as pkm;
import 'package:merk_field/pickup/pickup_screen.dart' as pk;
import 'package:merk_field/pickup/share_out.dart';
import 'package:merk_field/pickup/store.dart';
import 'package:merk_field/screens/route_screen.dart';
import 'package:merk_field/wiring.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

Future<void> _fonts() async {
  final inter = FontLoader('Inter');
  for (final w in [500, 600, 700]) {
    inter.addFont(rootBundle.load('assets/fonts/Inter-$w.ttf'));
  }
  await inter.load();
  for (final f in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']) {
    final file = File('/home/box/flutter/bin/cache/artifacts/material_fonts/$f');
    if (file.existsSync()) {
      final roboto = FontLoader('Roboto');
      roboto.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      await roboto.load();
    }
  }
  final iconFile = File('/home/box/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (iconFile.existsSync()) {
    final icons = FontLoader('MaterialIcons');
    icons.addFont(Future.value(ByteData.sublistView(iconFile.readAsBytesSync())));
    await icons.load();
  }
}

void main() {
  setUpAll(_fonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final savedNative = pickupNativeEmail;
  final savedShare = pickupShareSheet;
  final savedLaunch = pickupLaunchUrl;
  final savedAndroid = pickupAndroidEmail;
  tearDown(() {
    pickupNativeEmail = savedNative;
    pickupShareSheet = savedShare;
    pickupLaunchUrl = savedLaunch;
    pickupAndroidEmail = savedAndroid;
  });

  Future<({PickupStore pickups, pkm.Pickup p, Directory docs, dynamic store, FakeHub hub})> setup() async {
    final docs = Directory.systemTemp.createTempSync('dec11');
    PickupStore.debugDocumentsDir = docs;
    final hub = FakeHub();
    final store = testStore(hub: hub, docs: docs);
    final pickups = PickupStore(documentsDir: docs);
    await pickups.load();
    final proj = await pickups.addProject(name: 'Prado Dam Spillway', number: '260411.2');
    final p = await pickups.addPickup(proj);
    p
      ..jobSite = 'Prado Dam Spillway'
      ..workOrder = 'WO3-26-03715'
      ..lat = 33.889466
      ..lon = -117.628406;
    pickups.settings.dispatchEmail = 'dispatch@example.com';
    await pickups.updatePickup(p);
    wirePickups(store, pickups, routePage: (p, proj) => RouteScreen(store: store, pickup: p, project: proj, showTiles: false, documentsDir: docs), docs: docs);
    return (pickups: pickups, p: p, docs: docs, store: store, hub: hub);
  }

  Future<void> waitReal(WidgetTester tester, bool Function() done, {int tries = 40}) async {
    for (var i = 0; i < tries && !done(); i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
  }

  Future<void> scrollTo(WidgetTester tester, Finder f) async {
    for (var i = 0; i < 20 && f.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -300));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
  }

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

  group('1. Double back on the route page', () {
    testWidgets('two quick back presses leave the route page only; the trace is still saved', (tester) async {
      final s = await setup();
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('open-pickup'),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => pk.PickupScreen(store: s.pickups, pickupId: s.p.id))),
                child: const Text('Pickup home'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.byKey(const ValueKey('open-pickup')));
      await tester.pumpAndSettle();
      final tr = find.byKey(const ValueKey('trace-route'));
      await scrollTo(tester, tr);
      await tester.tap(tr);
      await tester.pumpAndSettle();
      expect(find.byType(RouteScreen), findsOneWidget);
      await drawTrace(tester);

      // Two back presses while the route page is still saving its trace.
      await tester.binding.handlePopRoute();
      await tester.binding.handlePopRoute();
      await tester.pump();
      await waitReal(tester, () => find.byType(RouteScreen).evaluate().isEmpty);
      await waitReal(tester, () => File('${s.docs.path}/route_${s.p.id}.png').existsSync());

      expect(find.byType(RouteScreen), findsNothing, reason: 'route page closed');
      expect(find.byType(pk.PickupScreen), findsOneWidget, reason: 'pickup screen still open');
      expect(find.text('Pickup home'), findsNothing);
      expect(File('${s.docs.path}/route_${s.p.id}.png').existsSync(), isTrue, reason: 'route picture saved on leaving');
      expect((s.store.pickupRoutes[s.p.id] as List?)?.length ?? 0, greaterThanOrEqualTo(2));
    });
  });

  group('2. Double tap on Email', () {
    testWidgets('a second tap while the first is opening does nothing; one hub send', (tester) async {
      final s = await setup();
      var nativeCalls = 0;
      final gate = Completer<void>();
      pickupAndroidEmail = ({required recipient, required subject, required body, required attachments}) async => null;
      pickupNativeEmail = ({required recipient, required subject, required body, required attachments}) async {
        nativeCalls++;
        await gate.future;
        return true;
      };
      await tester.pumpWidget(MaterialApp(home: pk.PickupScreen(store: s.pickups, pickupId: s.p.id)));
      await tester.pumpAndSettle();
      final email = find.widgetWithText(FilledButton, 'Email');
      await scrollTo(tester, email);

      await tester.tap(email);
      await tester.pump();
      await tester.tap(email);
      await tester.pump();
      await tester.tap(email);
      await waitReal(tester, () => nativeCalls > 0, tries: 20);
      expect(nativeCalls, 1, reason: 'only the first tap opens the mail form');

      gate.complete();
      await waitReal(tester, () => s.hub.writes.any((r) => r.testKey == 'pickup-${s.p.id}'));
      final sends = s.hub.writes.where((r) => r.recordType == 'pickup_request' && r.testKey == 'pickup-${s.p.id}').length;
      expect(sends, 1, reason: 'single hub upsert on pickup-<id>');
      expect(nativeCalls, 1);
    });

    testWidgets('after the first Email finishes, Email works again', (tester) async {
      final s = await setup();
      var nativeCalls = 0;
      pickupAndroidEmail = ({required recipient, required subject, required body, required attachments}) async => null;
      pickupNativeEmail = ({required recipient, required subject, required body, required attachments}) async {
        nativeCalls++;
        return true;
      };
      await tester.pumpWidget(MaterialApp(home: pk.PickupScreen(store: s.pickups, pickupId: s.p.id)));
      await tester.pumpAndSettle();
      final email = find.widgetWithText(FilledButton, 'Email');
      await scrollTo(tester, email);
      await tester.tap(email);
      await waitReal(tester, () => nativeCalls >= 1);
      await waitReal(tester, () => s.hub.writes.any((r) => r.testKey == 'pickup-${s.p.id}'));
      await tester.pumpAndSettle();
      await tester.tap(email);
      await waitReal(tester, () => nativeCalls >= 2);
      expect(nativeCalls, 2);
    });
  });

  group('3. Android mail apps get the dispatch address in the mailto: link', () {
    testWidgets('Android compose used with recipient and pictures; no plugin, share or mailto', (tester) async {
      final s = await setup();
      final calls = <String>[];
      String? to;
      List<String> names = [];
      pickupAndroidEmail = ({required recipient, required subject, required body, required attachments}) async {
        calls.add('android');
        to = recipient;
        names = [for (final a in attachments) a.name];
        return true;
      };
      pickupNativeEmail = ({required recipient, required subject, required body, required attachments}) async {
        calls.add('plugin');
        return true;
      };
      pickupShareSheet = (params) async => calls.add('share');
      pickupLaunchUrl = (uri) async {
        calls.add('mailto');
        return true;
      };
      bool? opened;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                opened = await emailPickup(context: context, pickup: s.p, project: s.pickups.projectById(s.p.projectId)!, dispatchEmail: 'dispatch@example.com');
              },
              child: const Text('go'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await waitReal(tester, () => opened != null);
      expect(opened, isTrue);
      expect(calls, ['android']);
      expect(to, 'dispatch@example.com');
      expect(names, contains('pickup-map.png'));
    });

    testWidgets('no Android mail app: share sheet with the pictures (fallback kept)', (tester) async {
      final s = await setup();
      final calls = <String>[];
      pickupAndroidEmail = ({required recipient, required subject, required body, required attachments}) async {
        calls.add('android');
        return false;
      };
      pickupNativeEmail = ({required recipient, required subject, required body, required attachments}) async {
        calls.add('plugin');
        return true;
      };
      int sharedFiles = -1;
      pickupShareSheet = (params) async {
        calls.add('share');
        sharedFiles = params.files?.length ?? 0;
      };
      bool? opened;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                opened = await emailPickup(context: context, pickup: s.p, project: s.pickups.projectById(s.p.projectId)!, dispatchEmail: 'dispatch@example.com');
              },
              child: const Text('go'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await waitReal(tester, () => opened != null);
      expect(calls, ['android', 'share']);
      expect(sharedFiles, greaterThanOrEqualTo(1));
    });

    testWidgets('not Android (iPhone): unchanged, flutter_email_sender path', (tester) async {
      final s = await setup();
      final calls = <String>[];
      // Real default pickupAndroidEmail returns null off Android.
      pickupNativeEmail = ({required recipient, required subject, required body, required attachments}) async {
        calls.add('plugin:$recipient');
        return true;
      };
      pickupShareSheet = (params) async => calls.add('share');
      bool? opened;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                opened = await emailPickup(context: context, pickup: s.p, project: s.pickups.projectById(s.p.projectId)!, dispatchEmail: 'dispatch@example.com');
              },
              child: const Text('go'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await waitReal(tester, () => opened != null);
      expect(calls, ['plugin:dispatch@example.com']);
    });
  });
}
