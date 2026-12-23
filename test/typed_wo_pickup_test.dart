// GB-78 (Dec 6, part 2): the WO is typed on the test; a dispatch number is
// Pending; Pickup Request from a day (linked, filled, several tests); one
// name = one mix on Upload Mix.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/hub/work_orders.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/from_day.dart';
import 'package:merk_field/pickup/models.dart' as pm;
import 'package:merk_field/pickup/pickup_screen.dart' as pk;
import 'package:merk_field/pickup/store.dart';
import 'package:merk_field/screens/day_screen.dart';
import 'package:merk_field/screens/home_screen.dart';
import 'package:merk_field/screens/mix_form_screen.dart';
import 'package:merk_field/screens/projects_screen.dart';
import 'package:merk_field/screens/sample_screen.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/theme.dart';
import 'package:merk_field/wiring.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

/// Review pictures are written only when MERK_SHOTS_OUT is set.
final String _out = Platform.environment['MERK_SHOTS_OUT'] ?? '';

class _Hub extends FakeHub {
  final calls = <(String?, String)>[];
  @override
  Future<HubTarget> resolve({String? workOrderId, String woNumber = '', bool requireWorkOrder = true}) {
    calls.add((workOrderId, woNumber));
    return super.resolve(workOrderId: workOrderId, woNumber: woNumber, requireWorkOrder: requireWorkOrder);
  }
}

MasterWorkOrder _dispatch({String id = 'wo-dec7', String number = '120726-097', DateTime? date}) =>
    MasterWorkOrder(id: id, number: number, projectId: 'hub-p', projectNumber: '260347.3', projectName: 'Prado', workDate: date ?? DateTime(2026, 12, 5));

/// A tested sample: mix, truck, cast time, readings.
Future<FieldSample> _test(FieldStore store, FieldDay d, {String mix = 'SC0339610A', String truck = '12', int castHour = 9}) async {
  final s = await store.addSample(d);
  s.truck = truck;
  s.mix['mix_id'] = mix;
  s.results[ResultField.slump] = '4.0';
  s.times[TruckTime.cast] = DateTime(d.date.year, d.date.month, d.date.day, castHour, 15);
  await store.changed();
  return s;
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
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('WO typed on the test', () {
    test('two WOs on one day: each test goes up under its own WO, sample IDs follow, resend updates in place', () async {
      final hub = _Hub();
      final store = testStore(hub: hub);
      final d = await openWorkOrderDay(store, _dispatch());
      expect(d.woNumber, '', reason: 'a dispatch number is not a WO');
      final a = await _test(store, d);
      final b = await _test(store, d, mix: 'F35-35', truck: '14');
      expect(dayWoLabel(d), 'Pending');
      expect(autoInfo(a, 'field_sample_id', day: d), '1'); // +22 (Chris OK, Dec 23): plain sample number
      a.woNumber = 'WO1-26-11111';
      b.woNumber = 'WO1-26-22222';
      await store.changed();
      expect(dayWoLabel(d), 'WO1-26-11111, WO1-26-22222');
      expect(autoInfo(a, 'field_sample_id', day: d), '1'); // +22 (Chris OK, Dec 23): plain sample number
      expect(autoInfo(b, 'field_sample_id', day: d), '2'); // +22 (Chris OK, Dec 23): plain sample number
      await store.sendDay(d);
      expect(hub.calls.first.$1, 'wo-dec7', reason: "both tests go on the one Master work order (the day's)");
      expect(d.workOrderId, isNotNull);
      expect(hub.rows['concrete_sample|${a.id}']!.details['work_order_number'], 'WO1-26-11111');
      expect(hub.rows['concrete_sample|${b.id}']!.details['work_order_number'], 'WO1-26-22222');
      expect(hub.rows['concrete_sample|${a.id}']!.sampleId, '1'); // +22 (Chris OK, Dec 23): plain sample number
      expect(hub.count('concrete_sample'), 2);
      final inserts = hub.inserts;
      // Fix a wrong WO on one test and send again: same row, no copy.
      b.woNumber = 'WO1-26-33333';
      await store.changed();
      expect(b.isSentAndCurrent, isFalse);
      await store.sendSample(b);
      expect(hub.inserts, inserts, reason: 'no duplicate');
      expect(hub.count('concrete_sample'), 2);
      expect(hub.rows['concrete_sample|${b.id}']!.details['work_order_number'], 'WO1-26-33333');
      expect(hub.rows['concrete_sample|${b.id}']!.sampleId, '2'); // +22 (Chris OK, Dec 23): plain sample number
    });

    test('the day WO is the default; a test can override it; anything but a valid WO is Pending and sends blank', () async {
      final hub = _Hub();
      final store = testStore(hub: hub);
      final d = await openWorkOrderDay(store, _dispatch());
      final a = await _test(store, d);
      final b = await _test(store, d, truck: '14');
      await store.editDay(d, date: d.date, woNumber: 'WO1-26-12345');
      expect(sampleWo(d, a), 'WO1-26-12345');
      b.woNumber = '120726-097'; // a dispatch number typed by mistake: Pending, never blocked
      expect(sampleWo(d, b), '');
      expect(autoInfo(b, 'field_sample_id', day: d), '2'); // +22 (Chris OK, Dec 23): plain sample number
      expect(b.woNumber, '120726-097', reason: 'what was typed is kept exactly');
      await store.sendDay(d);
      expect(hub.rows['concrete_sample|${a.id}']!.details['work_order_number'], 'WO1-26-12345');
      expect(hub.rows['concrete_sample|${b.id}']!.details['work_order_number'], '');
      expect(hub.rows['concrete_sample|${b.id}']!.sampleId, '2'); // +22 (Chris OK, Dec 23): plain sample number
    });

    test('a WO typed as w03-26-03708 or W03-26-03708 is stored and sent as WO3-26-03708; W12-26-30202 stays Pending', () async {
      final hub = _Hub();
      final store = testStore(hub: hub);
      final d = await openWorkOrderDay(store, _dispatch());
      final a = await _test(store, d);
      final b = await _test(store, d, truck: '14');
      final c = await _test(store, d, truck: '15');
      await store.editDay(d, date: d.date, woNumber: 'w03-26-03708');
      expect(d.woNumber, 'WO3-26-03708', reason: 'stored in the one written form');
      a.woNumber = 'W01-26-30418';
      b.woNumber = 'W12-26-30202';
      await store.changed();
      expect(sampleWo(d, a), 'WO1-26-30418');
      expect(sampleWo(d, b), '', reason: 'W12 is not a WO format: Pending');
      expect(sampleWo(d, c), 'WO3-26-03708');
      await store.sendDay(d);
      expect(hub.rows['concrete_sample|${a.id}']!.details['work_order_number'], 'WO1-26-30418');
      expect(hub.rows['concrete_sample|${b.id}']!.details['work_order_number'], '');
      expect(hub.rows['concrete_sample|${c.id}']!.details['work_order_number'], 'WO3-26-03708');
      expect(hub.rows['concrete_sample|${c.id}']!.sampleId, '3'); // +22 (Chris OK, Dec 23): plain sample number
    });

    test('a typed WO survives a restart', () async {
      final docs = Directory.systemTemp.createTempSync('typedwo');
      final hub = FakeHub();
      final store = testStore(hub: hub, docs: docs);
      final d = await openWorkOrderDay(store, _dispatch());
      final a = await _test(store, d);
      a.woNumber = 'WO1-26-12345';
      await store.sendSample(a);
      await store.changed();
      final b = testStore(hub: hub, docs: docs);
      await b.load();
      final d2 = b.projects.single.days.single;
      expect(d2.samples.single.woNumber, 'WO1-26-12345');
      expect(d2.workOrderId, d.workOrderId);
      expect(dayWoLabel(d2), 'WO1-26-12345');
      expect(d2.samples.single.isSentAndCurrent, isTrue);
      await b.sendSample(d2.samples.single);
      expect(hub.count('concrete_sample'), 1);
    });
  });

  group('Pickup Request from a day', () {
    Future<({FieldStore store, PickupStore pickups, FieldProject project, FieldDay day, _Hub hub, Directory docs})> setup() async {
      final docs = Directory.systemTemp.createTempSync('pickupday');
      final hub = _Hub();
      final store = testStore(hub: hub, docs: docs);
      final pickups = PickupStore(documentsDir: docs);
      await pickups.load();
      wirePickups(store, pickups, docs: docs);
      final d = await openWorkOrderDay(store, _dispatch());
      return (store: store, pickups: pickups, project: store.projectOfDay(d)!, day: d, hub: hub, docs: docs);
    }

    test('4 tests from one load go on one pickup; each is filled from its test, linked to the day', () async {
      final t = await setup();
      final tests = [for (var i = 0; i < 4; i++) await _test(t.store, t.day, truck: '12', castHour: 9)];
      for (final s in tests) {
        s.woNumber = 'WO1-26-12345';
      }
      await t.store.changed();
      final p = await pickupFromDay(t.pickups, t.project, t.day, tests);
      expect(p.dayId, t.day.id);
      expect(p.jobSite, 'Prado');
      expect(t.pickups.projectById(p.projectId)!.number, '260347.3');
      expect(p.workOrder, 'WO1-26-12345');
      expect(p.date, DateTime(2026, 12, 5));
      expect(p.samples.length, 4);
      expect(p.samples.map((s) => s.testId).toList(), [for (final s in tests) s.id]);
      expect(p.samples.map((s) => s.mixId).toSet(), {'SC0339610A'});
      expect(p.samples.map((s) => s.setId).toList(), ['1', '2', '3', '4']); // +22 (Chris OK, Dec 23): plain sample number
      expect(p.samples.every((s) => s.sets == 1 && s.perSet == 5 && s.castAt == DateTime(2026, 12, 5, 9, 15)), isTrue);
      expect(p.totalSpecimens, 20);
    });

    test('two mixes, one pickup; the WO stays Pending until typed; a smaller choice only takes those tests', () async {
      final t = await setup();
      final a = await _test(t.store, t.day, mix: 'SC0339610A');
      final b = await _test(t.store, t.day, mix: 'F35-35', truck: '14', castHour: 11);
      final c = await _test(t.store, t.day, mix: 'F35-35', truck: '15', castHour: 12);
      final p = await pickupFromDay(t.pickups, t.project, t.day, [a, b, c]);
      expect(p.samples.map((s) => s.mixId).toList(), ['SC0339610A', 'F35-35', 'F35-35']);
      expect(p.workOrder, '', reason: 'Pending: nothing typed yet');
      expect(p.samples.map((s) => s.setId).toList(), ['1', '2', '3']); // +22 (Chris OK, Dec 23): plain sample number
      expect(p.samples[1].castAt, DateTime(2026, 12, 5, 11, 15));
      final two = await pickupFromDay(t.pickups, t.project, t.day, [b, c]);
      expect(identical(two, p), isFalse);
      expect(two.samples.map((s) => s.testId).toList(), [b.id, c.id]);
      // Same day, same tests again: opens the one already made.
      final again = await pickupFromDay(t.pickups, t.project, t.day, [c, b]);
      expect(identical(again, two), isTrue);
      expect(t.pickups.pickups.length, 2);
      expect(t.pickups.projects.length, 1, reason: 'the same project, not a copy');
    });

    test('survives a restart; resend updates the same row; it goes on the day\'s Master work order', () async {
      final t = await setup();
      final a = await _test(t.store, t.day);
      final b = await _test(t.store, t.day, mix: 'F35-35', truck: '14');
      a.woNumber = 'WO1-26-12345';
      b.woNumber = 'WO1-26-12345';
      final p = await pickupFromDay(t.pickups, t.project, t.day, [a, b]);
      final proj = t.pickups.projectById(p.projectId)!;
      // Restart: pickup store and day store from disk.
      final pickups2 = PickupStore(documentsDir: t.docs);
      await pickups2.load();
      final p2 = pickups2.pickupById(p.id)!;
      expect(p2.dayId, t.day.id);
      expect(p2.samples.map((s) => s.testId).toList(), [a.id, b.id]);
      expect(p2.samples.map((s) => s.setId).toList(), ['1', '2']); // +22 (Chris OK, Dec 23): plain sample number
      expect(p2.workOrder, 'WO1-26-12345');
      final store2 = testStore(hub: t.hub, docs: t.docs);
      await store2.load();
      wirePickups(store2, pickups2, docs: t.docs);
      final day2 = store2.projects.single.days.single;
      expect(day2.id, t.day.id);
      // Send, then send again (and again after a restart): one hub row.
      await store2.sendPickup(p2, pickups2.projectById(p2.projectId)!);
      await store2.sendPickup(p2, proj);
      expect(t.hub.count('pickup_request'), 1);
      expect(t.hub.inserts, 1);
      expect(t.hub.updates, 1);
      final row = t.hub.rows['pickup_request|pickup-${p.id}']!;
      expect(row.details['day_id'], t.day.id);
      expect(row.details['work_order_number'], 'WO1-26-12345');
      expect(row.details['work_date'], '2026-12-05');
      expect((row.details['samples'] as List).length, 2);
      expect(t.hub.calls.last.$1, day2.workOrderId, reason: "goes on the day's Master work order");
      // Only the tests on this pickup get the confirmed line.
      expect(day2.samples.every((s) => s.pickupConfirmedAt != null), isTrue);
    });

    test('a test left off the pickup does not get the confirmed line', () async {
      final t = await setup();
      final a = await _test(t.store, t.day);
      final b = await _test(t.store, t.day, truck: '14');
      final p = await pickupFromDay(t.pickups, t.project, t.day, [a]);
      await t.store.sendPickup(p, t.pickups.projectById(p.projectId)!);
      expect(a.pickupConfirmedAt, isNotNull);
      expect(b.pickupConfirmedAt, isNull);
    });

    test('a day pickup on a day with no tests opens the one already made, even after a blank line was added', () async {
      final t = await setup();
      final one = await pickupFromDay(t.pickups, t.project, t.day, const []);
      one.samples.add(pm.Sample(id: 'blank-extra'));
      await t.pickups.updatePickup(one);
      final two = await pickupFromDay(t.pickups, t.project, t.day, const []);
      expect(identical(two, one), isTrue);
      expect(t.pickups.pickups.length, 1);
    });

    test('a pickup started on the Pickup home screen works as before (no day link)', () async {
      final t = await setup();
      final proj = await t.pickups.addProject(name: 'Prado', number: '260347.3');
      final p = await t.pickups.addPickup(proj);
      p
        ..jobSite = 'Prado'
        ..workOrder = 'W01-26-31540';
      await t.pickups.updatePickup(p);
      expect(p.dayId, '');
      expect(p.toJson().containsKey('dayId'), isFalse);
      expect(p.samples.single.toJson().containsKey('testId'), isFalse);
      await t.store.sendPickup(p, proj);
      final row = t.hub.rows['pickup_request|pickup-${p.id}']!;
      expect(row.details.containsKey('day_id'), isFalse);
      expect(t.hub.calls.last, (null, 'W01-26-31540'));
    });
  });

  group('one name, one mix on Upload Mix', () {
    test('same name (case and spaces ignored) updates that mix in place; no match makes a new mix', () {
      final f35 = SavedMix(id: 'f35', nickname: 'Prado deck', fields: {'official_name': 'F35-35', 'mix_id': 'F35-35', 'slump_min_in': '3', 'air_max_pct': '6'});
      final other = SavedMix(id: 'o', fields: {'official_name': '4000 PSI Pump'});
      final mixes = [other, f35];
      expect(savedMixByName(mixes, ' f35 -35 ')!.id, 'f35');
      expect(savedMixByName(mixes, '4000psi pump')!.id, 'o');
      expect(savedMixByName(mixes, ''), isNull);
      final r = mixForUpload(
        mixes,
        {'official_name': 'F35 - 35', 'slump_min_in': '4', 'air_max_pct': ''},
        materials: const ['Cement 564 lb'],
        sourceFile: 'F35-35 rev2.pdf',
        photoPath: 'field_photos/x.jpg',
      );
      expect(r.matched, isTrue);
      expect(r.mix.id, 'f35');
      expect(r.mix.nickname, 'Prado deck');
      expect(r.mix.fields['slump_min_in'], '4');
      expect(r.mix.fields['air_max_pct'], '6', reason: 'a blank read never wipes a value');
      expect(r.mix.fields['official_name'], 'F35 - 35');
      expect(identical(r.mix, f35), isFalse, reason: 'backing out leaves the saved mix alone');
      expect(f35.fields['slump_min_in'], '3');
      final fresh = mixForUpload(mixes, {'official_name': 'New Mix 5000'}, materials: const [], sourceFile: 'n.pdf', photoPath: '');
      expect(fresh.matched, isFalse);
      expect(mixes.any((m) => m.id == fresh.mix.id), isFalse);
    });

    testWidgets('Save Mix on a matched upload updates the saved mix (no second copy)', (tester) async {
      final store = testStore();
      final f35 = SavedMix(id: 'f35', nickname: 'Prado deck', fields: {'official_name': 'F35-35'});
      store.mixes.add(f35);
      final r = mixForUpload(store.mixes, {'official_name': 'f35-35', 'slump_min_in': '4'}, materials: const [], sourceFile: 'a.pdf', photoPath: '');
      tester.view.physicalSize = const Size(780, 1960);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: merkTheme(),
          home: MixFormScreen(store: store, mix: r.mix, isNew: !r.matched, upload: const UploadInfo('a.pdf', 2, '')),
        ),
      );
      await tester.pump();
      await tester.scrollUntilVisible(find.byKey(const ValueKey('mix-save')), 200, scrollable: find.byType(Scrollable).first);
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('mix-save')));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      expect(store.mixes.length, 1);
      expect(store.mixById('f35')!.fields['slump_min_in'], '4');
      expect(store.mixById('f35')!.nickname, 'Prado deck');
    });
  });

  testWidgets('screens: WO typed on a test, Pending on a dispatch number, Pickup Request from a day', (tester) async {
    await _fonts();
    final docs = Directory.systemTemp.createTempSync('typedshots');
    final store = testStore(hub: _Hub()..online = false, docs: docs);
    final pickups = PickupStore(documentsDir: docs);
    await tester.runAsync(pickups.load);
    wirePickups(store, pickups, docs: docs);
    late FieldDay day;
    late FieldSample a, b, c;
    await tester.runAsync(() async {
      day = await openWorkOrderDay(store, _dispatch());
      a = await _test(store, day, castHour: 8);
      b = await _test(store, day, mix: 'F35-35', truck: '14', castHour: 10);
      c = await _test(store, day, mix: 'F35-35', truck: '14', castHour: 10);
    });
    final proj = store.projectOfDay(day)!;
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> show(Widget child, {double h = 1688}) async {
      tester.view.physicalSize = Size(780, h);
      tester.view.devicePixelRatio = 2;
      await tester.binding.setSurfaceSize(Size(390, h / 2));
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('shot'),
          child: MaterialApp(key: UniqueKey(), theme: merkTheme(), debugShowCheckedModeBanner: false, home: child),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
    }

    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.binding.setSurfaceSize(null);
    });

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

    // Dispatch number = Pending, on the days list and the picker.
    await show(ProjectDaysScreen(store: store, project: proj));
    expect(find.text('WO Pending · 3 samples'), findsOneWidget);
    expect(find.textContaining('120726-097'), findsNothing);
    await shot('11_days_dispatch_number_pending');

    // Type the WO on a test.
    await show(SampleScreen(store: store, day: day, sample: a));
    expect(find.text('WO Pending · 12/05/26'), findsOneWidget);
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('s-wo')), matching: find.byType(TextField)), 'w03-26-03708');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle();
    expect(a.woNumber, 'WO3-26-03708');
    expect(find.text('WO3-26-03708 · 12/05/26'), findsOneWidget);
    await shot('10_sample_wo_typed');
    b.woNumber = 'WO3-26-03708';
    c.woNumber = 'WO3-26-03708';
    await tester.runAsync(store.changed);

    // The day page: the Pickup Request button.
    await show(DayScreen(store: store, day: day), h: 1900);
    expect(find.byKey(const ValueKey('day-pickup')), findsOneWidget);
    expect(find.text('Pickup Request'), findsOneWidget);
    await shot('12_day_page_pickup_button');

    // Choose the tests (all on by default).
    await tester.ensureVisible(find.byKey(const ValueKey('day-pickup')));
    await tester.tap(find.byKey(const ValueKey('day-pickup')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pickup-pick-1')), findsOneWidget);
    expect(tester.widget<CheckboxListTile>(find.byKey(const ValueKey('pickup-pick-3'))).value, isTrue);
    await shot('13_pickup_choose_tests');
    await tester.tap(find.byKey(const ValueKey('pickup-pick-go')));
    await settle();
    expect(pickups.pickups.length, 1);
    final made = pickups.pickups.single;
    expect(made.dayId, day.id);
    expect(made.samples.length, 3);
    // The prefilled pickup.
    await show(pk.PickupScreen(store: pickups, pickupId: made.id), h: 2400);
    expect(find.text('WO3-26-03708'), findsWidgets);
    expect(find.text('Sample 1 · 1'), findsOneWidget); // +22 (Chris OK, Dec 23): plain sample number
    await shot('14_pickup_prefilled');
  });
}
