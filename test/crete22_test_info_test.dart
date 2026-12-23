
// 1.0.0+22 (Chris, Dec 23 2026): Test Info fixes from the Dec 22/23 night pour
// (Sample 1, WO1-26-32987, mix RRM20034).
//  1. typed Test Info fields stay shown after scrolling away and back;
//  2. Date cast shows the Sampled date until Specimens cast is stamped;
//  3. Field sample ID defaults to the plain sample number and stays editable.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/models.dart' as pm;
import 'package:merk_field/pickup/report.dart' as pr;
import 'package:merk_field/report.dart';
import 'package:merk_field/screens/test_info_screen.dart';
import 'package:merk_field/send_wo.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

Finder tf(String key) => find.descendant(of: find.byKey(ValueKey('ti-$key')), matching: find.byType(TextField));
String shown(WidgetTester t, String key) => (t.widget(tf(key).first) as TextField).controller!.text;

/// Scrolls the Test Info list until [key]'s box is built.
Future<void> to(WidgetTester t, Finder sc, String key, {bool down = true}) async {
  for (var i = 0; i < 40 && find.byKey(ValueKey('ti-$key')).evaluate().isEmpty; i++) {
    await t.drag(sc, Offset(0, down ? -250 : 250));
    await t.pumpAndSettle();
  }
  await t.ensureVisible(find.byKey(ValueKey('ti-$key')));
  await t.pumpAndSettle();
}

Future<void> ends(WidgetTester t, Finder sc, {required bool bottom}) async {
  for (var i = 0; i < 12; i++) {
    await t.drag(sc, Offset(0, bottom ? -1500 : 1500));
    await t.pumpAndSettle();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(FieldStore, FieldProject, FieldDay, FieldSample)> night() async {
    final store = testStore(hub: FakeHub()..online = false);
    final p = await store.addProject(name: 'SR 57-60', number: '230383.1');
    final d = await store.addDay(p, date: DateTime(2026, 12, 22));
    d.woNumber = 'WO1-26-32987';
    final s = await store.addSample(d);
    s.batchedAt = DateTime(2026, 12, 22, 23, 14);
    s.times[TruckTime.placed] = DateTime(2026, 12, 22, 23, 50);
    s.times[TruckTime.sampled] = DateTime(2026, 12, 22, 23, 56);
    s.mix['mix_id'] = 'RRM20034';
    return (store, p, d, s);
  }

  Future<void> open(WidgetTester t, FieldStore store, FieldDay d, FieldSample s) async {
    t.view.physicalSize = const Size(1170, 2532); // iPhone-like: the list really scrolls
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(theme: merkTheme(), home: TestInfoScreen(store: store, day: d, sample: s)));
    await t.pumpAndSettle();
  }

  group('1. typed Test Info fields survive scrolling', () {
    testWidgets('type across sections, scroll to the bottom and back: every typed value still shows and is saved', (tester) async {
      final (store, _, d, s) = await tester.runAsync(night) as (FieldStore, FieldProject, FieldDay, FieldSample);
      await open(tester, store, d, s);
      final sc = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
      final typed = <String, String>{
        'field_sample_id': '1A',
        'weather': 'Cold',
        'general_location': '57/60',
        'design_strength_psi': '5500',
        'design_unit_weight_pcf': '145.2',
        'water_before_gal': '5',
        'sample_remarks': 'Night pour',
        'specimens_storage': 'Cure box 2',
      };
      for (final e in typed.entries) {
        await to(tester, sc, e.key);
        await tester.enterText(tf(e.key).first, e.value);
        await tester.pump();
      }
      // Number of specimens (its own box, not through _set).
      await to(tester, sc, 'count-${s.breaks.length}');
      await tester.enterText(tf('count-${s.breaks.length}').first, '6');
      await tester.pump();

      await ends(tester, sc, bottom: true);
      await ends(tester, sc, bottom: false);
      for (final e in typed.entries) {
        await to(tester, sc, e.key, down: true);
        expect(shown(tester, e.key), e.value, reason: '${e.key} after scrolling');
      }
      await to(tester, sc, 'count-${s.breaks.length}');
      expect(shown(tester, 'count-${s.breaks.length}'), '6', reason: 'Number of specimens after scrolling');

      // Saved on the sample.
      expect(s.info['field_sample_id'], '1A');
      expect(s.info['weather'], 'Cold');
      expect(s.info['design_strength_psi'], '5500');
      expect(s.info['water_before_gal'], '5');
      expect(s.info['sample_remarks'], 'Night pour');
      expect(s.info['specimens_count'], '6');

      // Leave and reopen: still there.
      await tester.pumpWidget(const SizedBox());
      await open(tester, store, d, s);
      expect(shown(tester, 'field_sample_id'), '1A');
      await to(tester, sc, 'sample_remarks');
      expect(shown(tester, 'sample_remarks'), 'Night pour');
    });

    testWidgets('typing keeps the cursor where it is (no jump while typing)', (tester) async {
      final (store, _, d, s) = await tester.runAsync(night) as (FieldStore, FieldProject, FieldDay, FieldSample);
      await open(tester, store, d, s);
      final sc = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
      await to(tester, sc, 'general_location');
      await tester.tap(tf('general_location').first);
      await tester.pump();
      tester.testTextInput.updateEditingValue(const TextEditingValue(text: '57/60', selection: TextSelection.collapsed(offset: 2)));
      await tester.pump();
      final c = (tester.widget(tf('general_location').first) as TextField).controller!;
      expect(c.text, '57/60');
      expect(c.selection.baseOffset, 2);
      expect(s.info['general_location'], '57/60');
    });
  });

  group('2. Date cast before Specimens cast is stamped', () {
    final day = FieldDay(id: 'd22', date: DateTime(2026, 12, 22));

    test('(a) sampled only: Date cast is the Sampled date (Dec 22 night pour, Sampled 11:56 PM)', () {
      final s = FieldSample(id: 'a', number: 1)..times[TruckTime.sampled] = DateTime(2026, 12, 22, 23, 56);
      expect(effectiveInfo(s, 'date_cast', day: day), '12/22/26');
      expect(effectiveCastAt(s), isNull, reason: 'the cast time itself is still blank');
    });

    test('(a2) Sampled after midnight: Date cast is the Sampled calendar day', () {
      final s = FieldSample(id: 'a2', number: 1)..times[TruckTime.sampled] = DateTime(2026, 12, 23, 0, 20);
      expect(effectiveInfo(s, 'date_cast', day: day), '12/23/26');
    });

    test('(b) sampled 12/22 11:59 PM, cast 12/23 12:01 AM: the cast wins, 12/23', () {
      final s = FieldSample(id: 'b', number: 1)
        ..times[TruckTime.sampled] = DateTime(2026, 12, 22, 23, 59)
        ..times[TruckTime.cast] = DateTime(2026, 12, 23, 0, 1);
      expect(effectiveInfo(s, 'date_cast', day: day), '12/23/26');
    });

    test('(b2) cast typed across midnight saved with the old date: still the real cast day 12/22', () {
      final s = FieldSample(id: 'b2', number: 1)
        ..times[TruckTime.sampled] = DateTime(2026, 12, 22, 23, 26)
        ..times[TruckTime.cast] = DateTime(2026, 12, 23, 23, 35);
      expect(effectiveInfo(s, 'date_cast', day: day), '12/22/26');
    });

    test('(c) neither stamped: blank', () {
      final s = FieldSample(id: 'c', number: 1);
      expect(effectiveInfo(s, 'date_cast', day: day), '');
    });

    test('hub test_info.date_cast carries the Sampled date; hub times.cast stays blank', () async {
      final (store, p, d, s) = await night();
      s.times[TruckTime.cast] = null;
      final h = sampleHubDetails(project: p, day: d, s: s);
      expect((h['test_info'] as Map)['date_cast'], '12/22/26');
      expect((h['times'] as Map)['cast'], isNull);
    });

    testWidgets('Test Info shows Date cast 12/22/26 with no cast stamp; a manual Date cast edit is kept', (tester) async {
      final (store, _, d, s) = await tester.runAsync(night) as (FieldStore, FieldProject, FieldDay, FieldSample);
      await open(tester, store, d, s);
      final sc = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
      await to(tester, sc, 'date_cast');
      expect(shown(tester, 'date_cast'), '12/22/26');
      // Tap Date cast, set 12/23/26 12:05 AM, Save.
      await tester.tap(tf('date_cast').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('edit-hour')), '12');
      await tester.enterText(find.byKey(const ValueKey('edit-minute')), '05');
      await tester.enterText(find.byKey(const ValueKey('edit-date')), '12/23/26');
      await tester.tap(find.byKey(const ValueKey('ampm-AM')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edit-save')));
      await tester.pumpAndSettle();
      expect(s.times[TruckTime.cast], DateTime(2026, 12, 23, 0, 5));
      expect(shown(tester, 'date_cast'), '12/23/26');
      await ends(tester, sc, bottom: true);
      await ends(tester, sc, bottom: false);
      await to(tester, sc, 'date_cast');
      expect(shown(tester, 'date_cast'), '12/23/26', reason: 'manual Date cast kept after scrolling');
    });
  });

  group('3. Field sample ID defaults to the plain sample number, editable', () {
    test('default 1, 2, 3 on screen value, hub, Review and send', () async {
      final (store, p, d, s) = await night();
      final s2 = await store.addSample(d);
      final s3 = await store.addSample(d);
      expect([s.number, s2.number, s3.number], [1, 2, 3]);
      expect(effectiveInfo(s, 'field_sample_id', day: d), '1');
      expect(effectiveInfo(s3, 'field_sample_id', day: d), '3');
      final h = sampleHubDetails(project: p, day: d, s: s);
      expect((h['sample'] as Map)['field_sample_id'], '1');
      expect((h['test_info'] as Map)['field_sample_id'], '1');
      expect(sampleReviewDetails(project: p, day: d, s: s3)['field_sample_id'], '3');
      expect(sendFieldSampleId(d, s2), '2');
      expect(sampleReportText(project: p, day: d, s: s), contains('Field sample ID: 1'));
    });

    test('typed override (3, 1A) is kept exactly everywhere', () async {
      final (store, p, d, s) = await night();
      for (final v in ['3', '1A']) {
        setInfo(s, 'field_sample_id', v);
        expect(effectiveInfo(s, 'field_sample_id', day: d), v);
        final h = sampleHubDetails(project: p, day: d, s: s);
        expect((h['sample'] as Map)['field_sample_id'], v);
        expect((h['test_info'] as Map)['field_sample_id'], v);
        expect(sampleReviewDetails(project: p, day: d, s: s)['field_sample_id'], v);
        expect(sendFieldSampleId(d, s), v);
        expect(sampleReportText(project: p, day: d, s: s), contains('Field sample ID: $v'));
      }
    });

    test('pickup email labels a plain-number set ID by its number, not its position', () {
      final pk = pm.Pickup(id: 'pk', projectId: 'pp', title: 'T', dayId: 'd22', date: DateTime(2026, 12, 22), samples: [
        pm.Sample(id: 'l1', testId: 'x1', sets: 1, perSet: 4, setId: '1'),
        pm.Sample(id: 'l3', testId: 'x3', sets: 1, perSet: 4, setId: '3'),
        pm.Sample(id: 'l4', testId: 'x4', sets: 1, perSet: 4, setId: 'WO1-26-32987-C04'),
      ]);
      final text = pr.buildReport(pickup: pk, project: pm.Project(id: 'pp', name: 'SR 57-60'));
      expect(text, contains('Sample 1\n'));
      expect(text, contains('Sample 3\n'));
      expect(text, contains('Sample 4\n'));
      expect(text, isNot(contains('Sample 2\n')));
    });

    testWidgets('screen shows 1; typing 1A sticks through scrolling and reopening', (tester) async {
      final (store, _, d, s) = await tester.runAsync(night) as (FieldStore, FieldProject, FieldDay, FieldSample);
      await open(tester, store, d, s);
      expect(shown(tester, 'field_sample_id'), '1');
      final sc = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
      await tester.enterText(tf('field_sample_id').first, '1A');
      await tester.pump();
      await ends(tester, sc, bottom: true);
      await ends(tester, sc, bottom: false);
      expect(shown(tester, 'field_sample_id'), '1A');
      await tester.pumpWidget(const SizedBox());
      await open(tester, store, d, s);
      expect(shown(tester, 'field_sample_id'), '1A');
      expect(s.info['field_sample_id'], '1A');
    });
  });
}
