import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/ambient_temp.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/screens/mix_form_screen.dart';
import 'package:merk_field/screens/sample_screen.dart';
import 'package:merk_field/screens/test_info_screen.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/theme.dart';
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

/// Prado day, 12/7/26, WO3-26-03715.
Future<({FieldStore store, FieldDay day, FieldSample s1})> _prado() async {
  final store = testStore(hub: FakeHub()..online = false, docs: Directory.systemTemp.createTempSync('dec7items'));
  final p = await store.addProject(name: 'Prado Dam Spillway PH II Preconstruction Testing', number: '260347.3');
  final d = await store.addDay(p, date: DateTime(2026, 12, 7), woNumber: 'WO3-26-03715', contractor: 'Barnard Construction Company, Inc.');
  final s1 = await store.addSample(d);
  s1
    ..truck = '1'
    ..load = '1'
    ..placement = 'Vault walls 1, 2 & 3'
    ..specimenSize = '6x12'
    ..breaks = ['7', '7', '28', '28', '56', '56'];
  s1.times[TruckTime.arrived] = DateTime(2026, 12, 7, 7, 20);
  s1.results[ResultField.ambient] = '49';
  s1.results[ResultField.concrete] = '53';
  s1.results[ResultField.slump] = '5.25';
  s1.results[ResultField.air] = '5.1';
  for (final e in {
    'weather': 'Cold',
    'specification': 'General Concrete',
    'general_location': 'Vault walls',
    'sampled_by': 'Merkley',
    'sampling_method': 'Chute',
    'mix': 'F35-410PRADO · F35-410 4,500 PSI LEVEL',
    'supplier': 'Barnard',
    'plant': 'Onsite Dry Plant',
    'design_strength_psi': '4500',
    'required_strength_psi': '4500',
    'acceptance_age_days': '28',
    'design_slump_min_in': '3',
    'design_slump_max_in': '5',
    'design_air_min_pct': '4',
    'design_air_max_pct': '7',
  }.entries) {
    setInfo(s1, e.key, e.value);
  }
  await store.changed();
  return (store: store, day: d, s1: s1);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => ambientTempNow = () async => null);

  group('Item 2: typed mix to Master Mix', () {
    test('typed Test Info mix maps back to the mix fields (mixToInfo reversed)', () async {
      final t = await _prado();
      final f = typedMixFields(t.s1, day: t.day);
      expect(f['mix_id'], 'F35-410PRADO');
      expect(f['official_name'], 'F35-410 4,500 PSI LEVEL');
      expect(f['supplier'], 'Barnard');
      expect(f['batch_plant'], 'Onsite Dry Plant');
      expect(f['design_strength_psi'], '4500');
      expect(f['slump_min_in'], '3');
      expect(f['air_max_pct'], '7');
      expect(f.containsKey('wc_ratio'), isFalse, reason: 'nothing invented');
    });
    test('a plain typed mix goes to Mix ID; nothing typed gives nothing', () async {
      final day = FieldDay(id: 'd', date: DateTime(2026, 12, 7));
      final s = FieldSample(id: 'x', number: 1);
      expect(typedMixFields(s, day: day), isEmpty);
      setInfo(s, 'mix', 'F35-410PRADO');
      expect(typedMixFields(s, day: day), {'mix_id': 'F35-410PRADO'});
    });

    testWidgets('no ticket + typed mix: the button opens New Mix prefilled, Save links it to the sample', (tester) async {
      final t = await tester.runAsync(_prado);
      await tester.pumpWidget(MaterialApp(theme: merkTheme(), home: SampleScreen(store: t!.store, day: t.day, sample: t.s1)));
      await tester.tap(find.byKey(const ValueKey('mix-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mix-save-ticket')));
      await tester.pumpAndSettle();
      expect(find.byType(MixFormScreen), findsOneWidget);
      expect(find.text('F35-410PRADO'), findsWidgets);
      final save = find.byKey(const ValueKey('mix-save'));
      await tester.scrollUntilVisible(save, 300, scrollable: find.descendant(of: find.byType(MixFormScreen), matching: find.byType(Scrollable)).first);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(t.store.mixes.where((m) => m.mixId == 'F35-410PRADO'), hasLength(1));
      expect(t.s1.mixRefId, isNotNull);
      expect(t.s1.mix['mix_id'], 'F35-410PRADO');
    });

    testWidgets('nothing typed and no ticket: same toast as today', (tester) async {
      final store = testStore();
      final p = await tester.runAsync(() => store.addProject(name: 'Prado'));
      final d = await tester.runAsync(() => store.addDay(p!, date: DateTime(2026, 12, 7)));
      final s = await tester.runAsync(() => store.addSample(d!));
      await tester.pumpWidget(MaterialApp(theme: merkTheme(), home: SampleScreen(store: store, day: d!, sample: s!)));
      await tester.tap(find.byKey(const ValueKey('mix-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mix-save-ticket')));
      await tester.pump();
      expect(find.text('Upload the truck ticket first.'), findsOneWidget);
      expect(find.byType(MixFormScreen), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('Item 4: Copy load info?', () {
    Future<void> tapNew(WidgetTester tester) async {
      await tester.scrollUntilVisible(find.byKey(const ValueKey('tile-new')), 300, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.byKey(const ValueKey('tile-new')));
      await tester.pumpAndSettle();
    }

    testWidgets('Yes = today\'s carry-over exactly; No = blank; dismissed = nothing made', (tester) async {
      final t = await tester.runAsync(_prado);
      final store = t!.store, day = t.day;
      await tester.pumpWidget(MaterialApp(theme: merkTheme(), home: SampleScreen(store: store, day: day, sample: t.s1)));
      await tapNew(tester);
      expect(find.text('Copy load info?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('copy-yes')));
      await tester.pumpAndSettle();
      final s2 = day.samples.last;
      expect(day.samples, hasLength(2));
      for (final k in stickyInfoKeys) {
        expect(s2.info[k], t.s1.info[k], reason: k);
      }
      expect(s2.specimenSize, '6x12');
      expect(s2.breaks, ['7', '7', '28', '28', '56', '56']);
      expect(s2.truck, '', reason: 'truck not added to the carry-over');
      expect(s2.load, '');
      expect(s2.times.values.every((v) => v == null), isTrue);
      expect(s2.results.values.every((v) => v.isEmpty), isTrue);
      expect(s2.hasAnyData, isFalse);

      await tapNew(tester);
      await tester.tap(find.byKey(const ValueKey('copy-no')));
      await tester.pumpAndSettle();
      final s3 = day.samples.last;
      expect(day.samples, hasLength(3));
      expect(s3.info, isEmpty);
      expect(s3.mix, isEmpty);
      expect(s3.photos, isEmpty);
      expect(s3.breaks, FieldSample(id: 'z', number: 9).breaks, reason: 'app defaults, nothing copied');
      expect(s3.measureId, isNull);

      await tapNew(tester);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(day.samples, hasLength(3));
    });

    test('store: copyLoadInfo defaults to today\'s behavior (Day page button unchanged)', () async {
      final t = await _prado();
      final a = await t.store.addSample(t.day);
      expect(a.info['weather'], 'Cold');
      final b = await t.store.addSample(t.day, copyLoadInfo: false);
      expect(b.info, isEmpty);
    });
  });

  group('Item 5: Ambient refresh button', () {
    testWidgets('tap replaces the box with the current temp; typing still works', (tester) async {
      final t = await tester.runAsync(_prado);
      ambientTempNow = () async => '58';
      await tester.pumpWidget(MaterialApp(theme: merkTheme(), home: SampleScreen(store: t!.store, day: t.day, sample: t.s1)));
      await tester.scrollUntilVisible(find.byKey(const ValueKey('ambient-refresh')), 300, scrollable: find.byType(Scrollable).first);
      expect(t.s1.results[ResultField.ambient], '49');
      await tester.tap(find.byKey(const ValueKey('ambient-refresh')));
      await tester.pumpAndSettle();
      expect(t.s1.results[ResultField.ambient], '58');
      await tester.enterText(find.byKey(const ValueKey('result-field-ambient')), '61');
      expect(t.s1.results[ResultField.ambient], '61');
    });

    testWidgets('no signal / no permission: box unchanged, no pop-up', (tester) async {
      final t = await tester.runAsync(_prado);
      ambientTempNow = () async => null;
      await tester.pumpWidget(MaterialApp(theme: merkTheme(), home: SampleScreen(store: t!.store, day: t.day, sample: t.s1)));
      await tester.scrollUntilVisible(find.byKey(const ValueKey('ambient-refresh')), 300, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.byKey(const ValueKey('ambient-refresh')));
      await tester.pumpAndSettle();
      expect(t.s1.results[ResultField.ambient], '49');
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      ambientTempNow = () async => throw const SocketException('offline');
      await tester.tap(find.byKey(const ValueKey('ambient-refresh')));
      await tester.pumpAndSettle();
      expect(t.s1.results[ResultField.ambient], '49');
    });

    testWidgets('opening a sample never fills Ambient by itself', (tester) async {
      var calls = 0;
      ambientTempNow = () async {
        calls++;
        return '70';
      };
      final store = testStore();
      final p = await tester.runAsync(() => store.addProject(name: 'Prado'));
      final d = await tester.runAsync(() => store.addDay(p!, date: DateTime(2026, 12, 7)));
      final s = await tester.runAsync(() => store.addSample(d!));
      await tester.pumpWidget(MaterialApp(theme: merkTheme(), home: SampleScreen(store: store, day: d!, sample: s!)));
      await tester.pumpAndSettle();
      expect(calls, 0);
      expect(s.results[ResultField.ambient] ?? '', '');
    });

    test('Open-Meteo answer parsing', () {
      expect(airTempFromResponse('{"current":{"time":"2026-12-07T09:30","temperature_2m":58.6}}'), '59');
      expect(airTempFromResponse('{"error":true}'), isNull);
      expect(airTempFromResponse('not json'), isNull);
    });
  });

  group('Item 6: Specification defaults to General Concrete', () {
    test('blank shows General Concrete; typed or carried wins; editable', () async {
      final day = FieldDay(id: 'd', date: DateTime(2026, 12, 7));
      final s = FieldSample(id: 'x', number: 1);
      expect(effectiveInfo(s, 'specification', day: day), 'General Concrete');
      setInfo(s, 'specification', 'Caltrans 90');
      expect(effectiveInfo(s, 'specification', day: day), 'Caltrans 90');
      final t = await _prado();
      t.s1.info['specification'] = 'General';
      final s2 = await t.store.addSample(t.day);
      expect(effectiveInfo(s2, 'specification', day: t.day), 'General', reason: 'carried value wins');
      expect(s2.hasAnyData, isFalse);
    });
  });

  testWidgets('screenshots of each new piece (Prado example data)', (tester) async {
    await _fonts();
    final t = await tester.runAsync(_prado);
    final store = t!.store, day = t.day, s1 = t.s1;
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.binding.setSurfaceSize(null);
    });
    Future<void> show(Widget child) async {
      await tester.pumpWidget(RepaintBoundary(key: const ValueKey('shot'), child: MaterialApp(key: UniqueKey(), theme: merkTheme(), debugShowCheckedModeBanner: false, home: child)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
    }

    Future<void> shot(String name) async {
      if (_out.isEmpty) return;
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(() async {
        final b = tester.renderObject(find.byKey(const ValueKey('shot'))) as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: 2);
        final data = await img.toByteData(format: ui.ImageByteFormat.png);
        await Directory(_out).create(recursive: true);
        await File('$_out/$name.png').writeAsBytes(data!.buffer.asUint8List());
      });
    }

    // Item 2
    await show(SampleScreen(store: store, day: day, sample: s1));
    await tester.tap(find.byKey(const ValueKey('mix-button')));
    await tester.pump(const Duration(milliseconds: 400));
    await shot('item2_a_mix_sheet');
    await tester.tap(find.byKey(const ValueKey('mix-save-ticket')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await shot('item2_b_new_mix_from_typed_test_info');

    // Item 5
    ambientTempNow = () async => '58';
    await show(SampleScreen(store: store, day: day, sample: s1));
    await tester.ensureVisible(find.text('Timeline'));
    await tester.pump();
    await Scrollable.ensureVisible(tester.element(find.text('Timeline')));
    await tester.pump(const Duration(milliseconds: 100));
    await shot('item5_a_ambient_refresh_before_49');
    await tester.tap(find.byKey(const ValueKey('ambient-refresh')));
    await tester.pump(const Duration(milliseconds: 200));
    await shot('item5_b_ambient_after_refresh_58');

    // Item 4
    await show(SampleScreen(store: store, day: day, sample: s1));
    await tester.scrollUntilVisible(find.byKey(const ValueKey('tile-new')), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const ValueKey('tile-new')));
    await tester.pump(const Duration(milliseconds: 400));
    await shot('item4_a_copy_load_info_dialog');
    await tester.tap(find.byKey(const ValueKey('copy-no')));
    await tester.pump(const Duration(milliseconds: 600));
    await shot('item4_b_after_no_blank_sample');

    // Item 6
    final blank = day.samples.last;
    await show(TestInfoScreen(store: store, day: day, sample: blank));
    await tester.scrollUntilVisible(find.byKey(const ValueKey('ti-specification')), 200, scrollable: find.byType(Scrollable).first);
    await Scrollable.ensureVisible(tester.element(find.byKey(const ValueKey('ti-specification'))), alignment: 0.3);
    await tester.pump(const Duration(milliseconds: 100));
    await shot('item6_specification_general_concrete');
  });
}
