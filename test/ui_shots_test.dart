import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/remote/remote_service.dart';
import 'package:merk_field/remote/remote_ui.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/home_screen.dart' as pk;
import 'package:merk_field/pickup/models.dart' as pkm;
import 'package:merk_field/pickup/pickup_screen.dart' as pk;
import 'package:merk_field/pickup/share_out.dart';
import 'package:merk_field/pickup/store.dart';
import 'package:merk_field/screens/day_screen.dart';
import 'package:merk_field/screens/home_screen.dart';
import 'package:merk_field/screens/measure_screen.dart';
import 'package:merk_field/screens/mix_form_screen.dart';
import 'package:merk_field/screens/mix_list_screen.dart';
import 'package:merk_field/screens/projects_screen.dart';
import 'package:merk_field/screens/route_screen.dart';
import 'package:merk_field/screens/sample_screen.dart';
import 'package:merk_field/screens/settings_screen.dart';
import 'package:merk_field/screens/test_info_screen.dart';
import 'package:merk_field/theme.dart';
import 'package:merk_field/wiring.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

/// Review pictures are written only when MERK_SHOTS_OUT is set.
final String _out = Platform.environment['MERK_SHOTS_OUT'] ?? '';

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

  testWidgets('render Crete Pro screens next to the storyboard', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _fonts();
    final docs = Directory.systemTemp.createTempSync('crete_shots');
    PickupStore.debugDocumentsDir = docs;
    final hub = FakeHub()..online = false;
    final store = testStore(hub: hub, docs: docs);
    final seed = await seedStoryboard(store);
    final day = seed.day, s3 = seed.s3;
    final pickups = PickupStore();
    await pickups.load();
    final pproj = await pickups.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
    final pick = await pickups.addPickup(pproj);
    pick
      ..jobSite = 'Harbor Blvd Bridge'
      ..workOrder = 'W01-26-31540'
      ..date = DateTime(2026, 11, 28)
      ..lat = 33.7
      ..lon = -118.2
      ..instructions = 'Cylinders in the cure box at the south abutment, next to the job trailer.'
      ..samples = [pkm.Sample(id: 'a', mixId: '4SP3410A', sets: 2, perSet: 4, castAt: DateTime(2026, 11, 28, 8, 9))];
    await pickups.updatePickup(pick);
    store.sentPickups.add(pick.id);
    wirePickups(store, pickups, routePage: (p, proj) => RouteScreen(store: store, pickup: p, project: proj, showTiles: false, documentsDir: docs), docs: docs);
    store.remote
      ..status = RemoteStatus.ready
      ..buttonId = 'remote-1';

    Future<void> size(double h) async {
      tester.view.physicalSize = Size(780, h);
      tester.view.devicePixelRatio = 2;
      await tester.binding.setSurfaceSize(Size(390, h / 2));
    }

    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.binding.setSurfaceSize(null);
    });

    Future<void> show(Widget child, {double h = 1688}) async {
      await size(h);
      await tester.pumpWidget(RepaintBoundary(
        key: const ValueKey('shot'),
        child: MaterialApp(key: UniqueKey(), theme: merkTheme(), debugShowCheckedModeBanner: false, home: child),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
    }

    Future<void> shot(String name) async {
      if (_out.isEmpty) return;
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(() async {
        final boundary = tester.renderObject(find.byKey(const ValueKey('shot'))) as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(_out).create(recursive: true);
        await File('$_out/$name.png').writeAsBytes(data!.buffer.asUint8List());
      });
    }

    Future<void> scrollTo(Finder f, {double align = 0.0}) async {
      if (f.evaluate().isEmpty) {
        await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
      }
      await tester.ensureVisible(f);
      await tester.pump();
      final ctx = tester.element(f);
      await Scrollable.ensureVisible(ctx, alignment: align);
      await tester.pump(const Duration(milliseconds: 50));
    }

    await show(HomeScreen(store: store, pickups: pickups));
    await shot('01_home');

    await show(SettingsScreen(store: store, pickups: pickups, signedInOverride: false), h: 1960);
    pickups.settings.dispatchEmail = '';
    await shot('02_settings');
    store.remote.status = RemoteStatus.scanning;
    await show(SettingsScreen(store: store, pickups: pickups, signedInOverride: false));
    final ctx0 = tester.element(find.byType(SettingsScreen));
    unawaited(showRemotePairingSheet(ctx0, store.remote));
    await tester.pump(const Duration(milliseconds: 400));
    await shot('02b_remote_pairing');
    store.remote.status = RemoteStatus.ready;

    await show(MixListScreen(store: store));
    await shot('03_master_mix_list');
    final m = store.mixes.first;
    await show(MixFormScreen(store: store, mix: m, isNew: true));
    await shot('04_mix_create_a');
    await scrollTo(find.byKey(const ValueKey('mix-wc_ratio')), align: 0.08);
    await shot('05_mix_create_b');
    final upMix = SavedMix(id: 'up', fields: Map.of(m.fields)..remove('air_min_pct'));
    await show(MixFormScreen(store: store, mix: upMix, isNew: true, upload: const UploadInfo('mix_design.pdf', 14, '')));
    await shot('06_mix_upload');

    await show(MeasureScreen(store: store));
    await shot('07_uw_measure_list');
    await tester.tap(find.byKey(const ValueKey('uw-add')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byKey(const ValueKey('uw-name')), 'Air meter 9');
    await tester.enterText(find.byKey(const ValueKey('uw-code')), 'AM-09');
    await tester.enterText(find.byKey(const ValueKey('uw-vom')), '0.2500');
    await tester.enterText(find.byKey(const ValueKey('uw-tare')), '8.05');
    FocusManager.instance.primaryFocus?.unfocus();
    await shot('08_uw_measure_add');

    await show(pk.HomeScreen(store: pickups));
    await shot('09_pickup_home');
    await show(pk.PickupScreen(store: pickups, pickupId: pick.id), h: 2160);
    await shot('10_pickup_top');
    pickupLaunchUrl = (_) async => true;
    pickups.settings.dispatchEmail = 'dispatch@example.com';
    await show(pk.PickupScreen(store: pickups, pickupId: pick.id), h: 2280);
    await scrollTo(find.text('Email'));
    await tester.tap(find.text('Email'));
    // Email now draws the map card picture (real async) before opening the mail form.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    ScaffoldMessenger.of(tester.element(find.text('Email'))).removeCurrentSnackBar();
    await tester.pump();
    await scrollTo(find.byKey(const ValueKey('pickup-send-note')), align: 1.0);
    await shot('11_pickup_send');
    hub.online = true;
    await show(RouteScreen(store: store, pickup: pick, project: pproj, showTiles: false, documentsDir: docs), h: 2200);
    final mapBox = tester.getRect(find.byKey(const ValueKey('trace-map')));
    final g = await tester.startGesture(mapBox.bottomLeft + const Offset(14, -22));
    for (var i = 1; i <= 24; i++) {
      final x = 14 + i * (mapBox.width - 50) / 24;
      final y = -22 - i * 4.4 - (i.isOdd ? 9 : 0);
      await g.moveTo(mapBox.bottomLeft + Offset(x, y));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await tester.pump();
    await shot('11b_pickup_route_trace');
    await tester.tap(find.byKey(const ValueKey('clean-line')));
    await tester.pump(const Duration(milliseconds: 300));
    await shot('11b_pickup_route');

    await show(ProjectsScreen(store: store));
    await shot('12_projects');
    await show(ProjectDaysScreen(store: store, project: seed.project));
    await shot('13_project_days');
    // Pickup sent above: samples 1 and 4 were already in Master, so the
    // confirmation line went out as an update of the same rows.
    await tester.runAsync(() => store.retryOutbox());
    expect(hub.count('concrete_sample'), 2);
    await show(DayScreen(store: store, day: day), h: 2000);
    await shot('14_day_samples');
    await show(DayNotesScreen(store: store, day: day));
    await shot('14b_day_notes');

    await show(SampleScreen(store: store, day: day, sample: s3), h: 2200);
    await shot('15_sample_top_untapped');
    await show(SampleScreen(store: store, day: day, sample: s3), h: 1960);
    await tester.tap(find.byKey(const ValueKey('remote-info')));
    await tester.pump(const Duration(milliseconds: 400));
    await shot('15b_sample_remote_info');

    s3.times[TruckTime.arrived] = DateTime(2026, 11, 28, 7, 42);
    s3.times[TruckTime.placed] = DateTime(2026, 11, 28, 7, 51);
    await show(SampleScreen(store: store, day: day, sample: s3));
    await scrollTo(find.text('Timeline'), align: 0.0);
    await tester.longPress(find.byKey(const ValueKey('tile-placed')));
    await tester.pump(const Duration(milliseconds: 400));
    await shot('16_sample_timeline_tapped');

    await show(SampleScreen(store: store, day: day, sample: s3));
    await tester.tap(find.byKey(const ValueKey('mix-button')));
    await tester.pump(const Duration(milliseconds: 400));
    await shot('17_sample_mix_sheet');

    fillResults(s3);
    await show(SampleScreen(store: store, day: day, sample: s3), h: 2000);
    await scrollTo(find.text('Timeline'), align: 0.0);
    await shot('18_sample_results');

    await show(SampleScreen(store: store, day: day, sample: s3), h: 1800);
    await scrollTo(find.byKey(const ValueKey('uw-box')));
    await tester.tap(find.byKey(const ValueKey('uw-box')));
    await tester.pump(const Duration(milliseconds: 300));
    await scrollTo(find.byKey(const ValueKey('result-slump')), align: 0.0);
    await shot('19_sample_uw_open');

    s3.times[TruckTime.cast] = null;
    final hold = Completer<String>();
    store.voice.testListen = (mode, prompt) => hold.future;
    await show(SampleScreen(store: store, day: day, sample: s3), h: 2000);
    await scrollTo(find.text('Timeline'), align: 0.0);
    unawaited(showVoiceCommand(tester.element(find.byType(SampleScreen)), store: store, sample: s3));
    await tester.pump(const Duration(milliseconds: 400));
    await shot('20_voice_command');
    hold.complete('');
    await tester.pump(const Duration(seconds: 2));
    store.voice.testListen = null;
    s3.times[TruckTime.cast] = DateTime(2026, 11, 28, 8, 9);

    await show(SampleScreen(store: store, day: day, sample: s3));
    await scrollTo(find.byKey(const ValueKey('result-air')), align: 0.0);
    await shot('21_sample_bottom');

    await show(TestInfoScreen(store: store, day: day, sample: s3), h: 2480);
    await shot('22_test_info_a');
    await show(TestInfoScreen(store: store, day: day, sample: s3), h: 2360);
    await scrollTo(find.text('Batch & design'), align: 0.0);
    await shot('23_test_info_b');
    await show(TestInfoScreen(store: store, day: day, sample: s3), h: 2480);
    await scrollTo(find.text('Times & quantities'), align: 0.0);
    await shot('24_test_info_c');
    await show(TestInfoScreen(store: store, day: day, sample: s3), h: 2120);
    await scrollTo(find.byKey(const ValueKey('ti-done')), align: 1.0);
    await shot('25_test_info_d');
  });
}
