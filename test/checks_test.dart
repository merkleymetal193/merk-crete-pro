import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/decimal_input.dart';
import 'package:merk_field/remote/remote_hardware.dart';
import 'package:merk_field/remote/remote_service.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/models.dart' as pkm;
import 'package:merk_field/pickup/store.dart';
import 'package:merk_field/report.dart';
import 'package:merk_field/sample_voice.dart';
import 'package:merk_field/screens/home_screen.dart';
import 'package:merk_field/screens/sample_screen.dart';
import 'package:merk_field/screens/settings_screen.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/theme.dart';
import 'package:merk_field/voice/voice_engine.dart';
import 'package:merk_field/voice/voice_parse.dart';
import 'package:merk_field/widgets/common.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

class FakeRemoteHardware extends RemoteHardware {
  late RemoteEvents events;
  @override
  Future<void> init(RemoteEvents events) async => this.events = events;
  @override
  Future<List<String>> knownButtons() async => ['b1'];
  @override
  Future<void> connect(String uuid) async {}
  @override
  Future<void> disconnect(String uuid) async {}
  @override
  Future<void> scanForNew() async {}
  @override
  Future<void> cancelScan() async {}
  @override
  Future<void> forget(String uuid) async {}
}

void tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(780, 5000);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget app(Widget home) => MaterialApp(theme: merkTheme(), builder: (c, child) => KeyboardDismissScope(child: child!), home: home);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('hub send', () {
    test('Send to Master writes the full row and the Review row, resend updates the same rows', () async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final seed = await seedStoryboard(store);
      fillResults(seed.s3);
      final r = await store.sendSample(seed.s3);
      expect(r.sent, 1);
      expect(hub.count('concrete_sample'), 1);
      expect(hub.count('concrete_sample_review'), 1);
      final full = hub.rows['concrete_sample|s3']!.details;
      expect(full['schema'], 'merk_crete_pro_concrete_sample_v1');
      expect(full['source_app'], 'MERK Crete Pro');
      expect(seed.s3.isSentAndCurrent, isTrue);
      // Review gets only the vital info.
      final review = hub.rows['concrete_sample_review|review-s3']!.details;
      expect(full['test_info'], isA<Map>());
      expect((full['test_info'] as Map).length, greaterThan(40));
      expect(review.containsKey('test_info'), isFalse);
      // edit then resend: same rows, updated
      seed.s3.results[ResultField.slump] = '5.0';
      expect(seed.s3.isSentAndCurrent, isFalse);
      await store.sendSample(seed.s3);
      expect(hub.count('concrete_sample'), 1);
      expect(hub.updates, greaterThanOrEqualTo(2));
      expect('${hub.rows['concrete_sample|s3']!.details}', contains('5.0'));
    });

    test('day Send to Master sends only the samples not yet sent (no duplicates)', () async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final seed = await seedStoryboard(store);
      final r = await store.sendDay(seed.day);
      expect(r.sent, 2); // samples 2 and 3
      expect(r.skipped, 2); // 1 and 4 already sent
      expect(hub.rows.keys.where((k) => k.startsWith('concrete_sample|')).toSet(), {'concrete_sample|s2', 'concrete_sample|s3'});
      expect(hub.count('field_day_notes'), 1);
      final again = await store.sendDay(seed.day);
      expect(again.sent, 0);
      expect(hub.inserts, 5); // 2 full + 2 review + 1 notes, nothing new
    });

    test('blank samples are never sent', () async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'P');
      final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'W1');
      final s = await store.addSample(d);
      final r = await store.sendSample(s);
      expect(r.sent, 0);
      expect(hub.writes, isEmpty);
      await store.sendDay(d);
      expect(hub.writes, isEmpty);
    });

    test('offline: saved, queued once, resent later with no duplicates', () async {
      final hub = FakeHub()..online = false;
      final store = testStore(hub: hub);
      final seed = await seedStoryboard(store);
      fillResults(seed.s3);
      final r1 = await store.sendSample(seed.s3);
      expect(r1.queued, 1);
      await store.sendSample(seed.s3);
      await store.sendDay(seed.day);
      expect(store.outbox.where((o) => o.kind == 'sample' && o.id == 's3').length, 1);
      expect(hub.writes, isEmpty);
      expect(await store.retryOutbox(), 0); // still offline
      hub.online = true;
      await store.retryOutbox();
      expect(store.outbox, isEmpty);
      expect(hub.count('concrete_sample'), 2); // s2 + s3
      final n = hub.inserts;
      await store.retryOutbox();
      await store.sendDay(seed.day);
      expect(hub.inserts, n);
    });

    test('two sends at once never race into two rows', () async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final seed = await seedStoryboard(store);
      fillResults(seed.s3);
      await Future.wait([store.sendSample(seed.s3), store.sendDay(seed.day), store.sendSample(seed.s3), store.retryOutbox()]);
      expect(hub.count('concrete_sample'), 2);
      expect(hub.inserts, 5);
    });

    test('pickup: saved to the hub (queued offline), and the sample report gets the confirmation line', () async {
      final hub = FakeHub()..online = false;
      final store = testStore(hub: hub);
      final seed = await seedStoryboard(store);
      fillResults(seed.s3);
      final proj = pkm.Project(id: 'pp', name: 'Harbor Blvd Bridge', number: '260412.1');
      final pick = pkm.Pickup(id: 'pk1', projectId: 'pp', title: 'Pickup 1', jobSite: 'Harbor Blvd Bridge', workOrder: 'W01-26-31540', date: DateTime(2026, 11, 28));
      final r = await store.sendPickup(pick, proj, emailed: true);
      expect(r.queued, 1);
      expect(store.sentPickups, contains('pk1'));
      final text = sampleReportText(project: seed.project, day: seed.day, s: seed.s3, measure: store.measureById('u1'));
      expect(text, contains('Pickup request sent: confirmed · '));
      hub.online = true;
      await store.retryOutbox();
      expect(hub.count('pickup_request'), 1);
      await store.sendPickup(pick, proj, emailed: true);
      expect(hub.count('pickup_request'), 1);
      expect(hub.rows['pickup_request|pickup-pk1']!.details['schema'], 'merk_crete_pro_pickup_request_v1');
    });
  });

  test('data survives a restart (projects, samples, mixes, measures, outbox, exact values)', () async {
    final hub = FakeHub()..online = false;
    final docs = Directory.systemTemp.createTempSync('crete_restart');
    final a = testStore(hub: hub, docs: docs);
    final seed = await seedStoryboard(a);
    fillResults(seed.s3);
    seed.s3.vom = '0.2500';
    seed.s3.tare = '8.05';
    seed.s3.gross = '44.25';
    await a.sendSample(seed.s3); // queued
    await a.save();
    final b = testStore(hub: hub, docs: docs);
    await b.load();
    final s = b.findSample('s3')!.day.samples.firstWhere((x) => x.id == 's3');
    expect(s.vom, '0.2500');
    expect(s.tare, '8.05');
    expect(s.gross, '44.25');
    expect(s.results[ResultField.slump], '4.5');
    expect(s.times[TruckTime.cast], DateTime(2026, 11, 28, 8, 9));
    expect(s.info['sampling_location'], 'Sta. 12+40, center');
    expect(b.mixes.length, 4);
    expect(b.measures.length, 3);
    expect(b.outbox.length, 1);
    expect(s1Sent(b), isTrue);
  });

  test('one decimal point only, typed digits kept exactly', () {
    const f = SingleDecimalFormatter();
    TextEditingValue v(String t) => TextEditingValue(text: t);
    expect(f.formatEditUpdate(v('4.5'), v('4.5.')).text, '4.5');
    expect(f.formatEditUpdate(v('4'), v('4..')).text, '4');
    expect(f.formatEditUpdate(v('0.250'), v('0.2500')).text, '0.2500');
    expect(f.formatEditUpdate(v(''), v('8.05')).text, '8.05');
  });

  group('voice', () {
    test('"degrees" ignored, "point" = ".", "o" = 0', () {
      final c = parseVoiceCommands('temp sixty six degrees slump four point five air two point o');
      expect(c.map((x) => x.summary).toList(), ['Concrete temp 66', 'Slump 4.5', 'Air 2.0']);
      final s = FieldSample(id: 'x', number: 1);
      applyVoiceCommands(s, parseVoiceCommands('unit weight 44 point 4 air temp 58'));
      expect(s.gross, '44.4');
      expect(s.results[ResultField.ambient], '58');
      applyVoiceCommands(s, parseVoiceCommands('delete air temp'));
      expect(s.results[ResultField.ambient], '');
    });

    test('no truck times in voice command', () {
      final s = FieldSample(id: 'x', number: 1);
      applyVoiceCommands(s, parseVoiceCommands('arrived 7 42 placed 7 51'));
      expect(s.times.values.whereType<DateTime>(), isEmpty);
    });

    test('a single held box takes the spoken number', () {
      final s = FieldSample(id: 'x', number: 1);
      applySpokenToField(s, ResultField.slump, 'four point five inches');
      expect(s.results[ResultField.slump], '4.5');
      applySpokenToField(s, ResultField.concrete, 'sixty six degrees');
      expect(s.results[ResultField.concrete], '66');
    });
  });

  group('Bluetooth remote', () {
    test('single click stamps on button-down (well under 0.5 s)', () async {
      final hw = FakeRemoteHardware();
      final remote = RemoteService(hardware: hw);
      await remote.start(savedId: 'b1');
      remote.status = RemoteStatus.ready;
      final s = FieldSample(id: 'x', number: 1);
      DateTime? stampedAt;
      remote.onDownStamp = () {
        s.times[TruckTime.arrived] = DateTime.now();
        stampedAt = DateTime.now();
        return true;
      };
      await Future<void>.delayed(const Duration(milliseconds: RemoteService.reconnectQuietMs + 50));
      final down = DateTime.now();
      hw.events.onDown!();
      expect(stampedAt, isNotNull);
      expect(stampedAt!.difference(down).inMilliseconds, lessThan(500));
      // the classified single click arrives later and changes nothing
      hw.events.onPress(const RemotePress(isHold: false, isSingleClick: true));
      expect(s.times[TruckTime.arrived], isNotNull);
    });

    test('double click and hold undo the provisional stamp and go to voice', () async {
      final hw = FakeRemoteHardware();
      final remote = RemoteService(hardware: hw);
      await remote.start(savedId: 'b1');
      remote.status = RemoteStatus.ready;
      await Future<void>.delayed(const Duration(milliseconds: RemoteService.reconnectQuietMs + 50));
      var stamps = 0, undos = 0, doubles = 0, holds = 0;
      remote.onDownStamp = () {
        stamps++;
        return true;
      };
      remote.onCancelDown = () => undos++;
      remote.onDouble = () => doubles++;
      remote.onHold = () => holds++;
      hw.events.onDown!();
      hw.events.onDown!(); // second press of the double click is ignored
      hw.events.onPress(const RemotePress(isHold: false, isSingleClick: false, isDoubleClick: true));
      expect((stamps, undos, doubles), (1, 1, 1));
      hw.events.onDown!();
      hw.events.onPress(const RemotePress(isHold: true, isSingleClick: false));
      expect((stamps, undos, holds), (2, 2, 1));
      // an old buffered press is dropped
      hw.events.onDown!();
      hw.events.onPress(const RemotePress(isHold: false, isSingleClick: true, wasQueued: true, clickAgeMs: 9000));
      expect(undos, 3);
    });

    testWidgets('on the Sample page a Bluetooth remote down stamps the next truck time; double undoes it', (tester) async {
      final hw = FakeRemoteHardware();
      final remote = RemoteService(hardware: hw);
      final store = FieldStore(hub: FakeHub(), documentsDir: Directory.systemTemp.createTempSync('f'), remote: remote, voice: VoiceEngine());
      final seed = await seedStoryboard(store);
      store.voice.testListen = (mode, p) async => '';
      await tester.runAsync(() => remote.start(savedId: 'b1'));
      remote.status = RemoteStatus.ready;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: RemoteService.reconnectQuietMs + 50)));
      await tester.pumpWidget(app(SampleScreen(store: store, day: seed.day, sample: seed.s3)));
      hw.events.onDown!();
      await tester.pump();
      expect(seed.s3.times[TruckTime.arrived], isNotNull);
      hw.events.onPress(const RemotePress(isHold: false, isSingleClick: true));
      hw.events.onDown!();
      await tester.pump();
      expect(seed.s3.times[TruckTime.placed], isNotNull);
      hw.events.onPress(const RemotePress(isHold: false, isSingleClick: false, isDoubleClick: true));
      await tester.pump();
      expect(seed.s3.times[TruckTime.placed], isNull);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  testWidgets('hub sign-in keeps PIN leading zeros, no autocorrect', (tester) async {
    final store = testStore();
    final pickups = PickupStore();
    String? gotEmail, gotPw;
    await tester.pumpWidget(app(SettingsScreen(store: store, pickups: pickups, signedInOverride: false, signIn: (e, p) async {
      gotEmail = e;
      gotPw = p;
    })));
    await tester.enterText(find.byKey(const ValueKey('hub-user')), ' CMerkley ');
    await tester.enterText(find.byKey(const ValueKey('hub-pin')), '0042');
    final pinField = tester.widget<TextField>(find.byKey(const ValueKey('hub-pin')));
    expect(pinField.autocorrect, isFalse);
    expect(pinField.enableSuggestions, isFalse);
    final userField = tester.widget<TextField>(find.byKey(const ValueKey('hub-user')));
    expect(userField.autocorrect, isFalse);
    await tester.tap(find.byKey(const ValueKey('hub-signin')));
    await tester.pump();
    expect(gotEmail, 'cmerkley@merk.example.com');
    expect(gotPw, 'merk-0042');
  });

  testWidgets('tapping outside a field dismisses the keyboard', (tester) async {
    final store = testStore();
    final seed = await seedStoryboard(store);
    await tester.pumpWidget(app(SampleScreen(store: store, day: seed.day, sample: seed.s3)));
    await tester.tap(find.byKey(const ValueKey('s-truck')));
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null || FocusManager.instance.primaryFocus?.debugLabel == 'EditableText', isTrue);
    await tester.tapAt(const Offset(200, 120)); // header area, not a field
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel == 'EditableText', isFalse);
  });

  testWidgets('typed values stay exact and there is no "Hold: any test" button', (tester) async {
    tall(tester);
    final store = testStore();
    final seed = await seedStoryboard(store);
    await tester.pumpWidget(app(SampleScreen(store: store, day: seed.day, sample: seed.s3)));
    await tester.enterText(find.byKey(const ValueKey('result-field-slump')), '4.50');
    await tester.enterText(find.byKey(const ValueKey('result-field-air')), '2.1.5');
    expect(seed.s3.results[ResultField.slump], '4.50');
    expect(seed.s3.results[ResultField.air], isNot(contains('1.5')));
    expect(find.textContaining('Hold: any test'), findsNothing);
    expect(find.textContaining('Siri'), findsNothing);
  });

  test('Test Info auto-fills from the mix and the sample; edits win', () async {
    final store = testStore();
    final seed = await seedStoryboard(store);
    fillResults(seed.s3);
    final d = seed.day, s = seed.s3;
    expect(effectiveInfo(s, 'field_sample_id', day: d), '3'); // +22 (Chris OK, Dec 23): plain sample number
    expect(effectiveInfo(s, 'supplier', day: d), 'Coastal Ready Mix');
    expect(effectiveInfo(s, 'design_strength_psi', day: d), '4000');
    expect(effectiveInfo(s, 'measured_slump_in', day: d), '4.5');
    expect(effectiveInfo(s, 'time_sampled', day: d), '7:55 AM');
    expect(effectiveInfo(s, 'time_in_truck_min', day: d), '27');
    expect(effectiveInfo(s, 'unit_weight_pcf', day: d), '144.8');
    expect(breaksLabel(s), '4x8 - 7, 28, 28, 28, H');
    setInfo(s, 'supplier', 'Other Rock Co');
    expect(effectiveInfo(s, 'supplier', day: d), 'Other Rock Co');
    setInfo(s, 'measured_slump_in', '4.75');
    expect(s.results[ResultField.slump], '4.75');
  });

  testWidgets('full real-day flow: project, WO day, sample, stamps, readings, mix, Test Info, pickup, day send', (tester) async {
    tall(tester);
    final hub = FakeHub();
    final docs = Directory.systemTemp.createTempSync('crete_flow');
    PickupStore.debugDocumentsDir = docs;
    final store = testStore(hub: hub, docs: docs);
    final seed = await seedStoryboard(store);
    store.projects.clear(); // start clean, keep mixes and measures
    final pickups = PickupStore();
    await tester.runAsync(pickups.load);
    await tester.pumpWidget(app(HomeScreen(store: store, pickups: pickups)));

    // New Project
    await tester.tap(find.text('New Project'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('projects-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('proj-save')));
    await tester.pumpAndSettle();
    expect(store.projects, isEmpty, reason: 'no blank project');
    await tester.enterText(find.byKey(const ValueKey('proj-name')), 'Harbor Blvd Bridge');
    await tester.enterText(find.byKey(const ValueKey('proj-number')), '260412.1');
    await tester.tap(find.byKey(const ValueKey('proj-save')));
    await tester.pumpAndSettle();
    expect(store.projects.single.name, 'Harbor Blvd Bridge');
    await tester.tap(find.text('Harbor Blvd Bridge').last);
    await tester.pumpAndSettle();

    // WO / day
    await tester.tap(find.byKey(const ValueKey('days-new')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('day-wo')), 'W01-26-31540');
    await tester.tap(find.byKey(const ValueKey('day-save')));
    await tester.pumpAndSettle();
    final day = store.projects.single.days.single;
    expect(day.woNumber, 'WO1-26-31540');
    if (find.byKey(const ValueKey('day-new-sample')).evaluate().isEmpty) {
      await tester.tap(find.textContaining('WO1-26-31540').first);
      await tester.pumpAndSettle();
    }

    // Sample
    await tester.tap(find.byKey(const ValueKey('day-new-sample')));
    await tester.pumpAndSettle();
    final s = day.samples.single;
    await tester.enterText(find.byKey(const ValueKey('s-truck')), '31');
    for (final t in ['arrived', 'placed', 'sampled']) {
      await tester.tap(find.byKey(ValueKey('tile-$t')));
      await tester.pump();
    }
    expect(s.times[TruckTime.sampled], isNotNull);
    expect(s.times[TruckTime.cast], isNull);

    // mix from Master Mix
    await tester.tap(find.byKey(const ValueKey('mix-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mix-load')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deck 4K').last);
    await tester.pumpAndSettle();
    expect(s.mix['mix_id'], '4SP3410A');

    // readings
    await tester.enterText(find.byKey(const ValueKey('result-field-concrete')), '66');
    await tester.enterText(find.byKey(const ValueKey('result-field-slump')), '4.5');
    await tester.enterText(find.byKey(const ValueKey('result-field-air')), '2.1');
    s.measureId = 'u1';
    s.tare = '8.05';
    s.vom = '0.2500';
    s.gross = '44.25';
    expect(s.unitWeightText, '144.8');

    // Test Info shows the auto-filled values
    await tester.scrollUntilVisible(find.byKey(const ValueKey('tile-info')), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const ValueKey('tile-info')));
    await tester.pumpAndSettle();
    expect(find.text('Test Info'), findsOneWidget);
    expect(find.text('Coastal Ready Mix'), findsWidgets);
    expect(find.text('1'), findsOneWidget); // +22 (Chris OK, Dec 23): plain sample number
    await tester.scrollUntilVisible(find.byKey(const ValueKey('ti-done')), 400, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ti-done')));
    await tester.pumpAndSettle();

    // pickup sent (email opened) -> confirmation on the sample report
    final proj = pkm.Project(id: 'pp', name: 'Harbor Blvd Bridge', number: '260412.1');
    final pick = pkm.Pickup(id: 'pk1', projectId: 'pp', title: 'Pickup 1', workOrder: 'W01-26-31540', date: DateTime(2026, 11, 28));
    await tester.runAsync(() => store.sendPickup(pick, proj, emailed: true));
    expect(sampleReportText(project: store.projects.single, day: day, s: s), contains('Pickup request sent: confirmed'));

    // day send
    Navigator.of(tester.element(find.byType(SampleScreen))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Not sent'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('day-send')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(hub.count('concrete_sample'), 1);
    expect(hub.count('concrete_sample_review'), 1);
    expect(hub.count('pickup_request'), 1);
    expect(find.textContaining('Sent'), findsWidgets);
    expect(seed.project.name, isNotEmpty);
  });
}

bool s1Sent(FieldStore b) => b.findSample('s1')!.day.samples.firstWhere((x) => x.id == 's1').isSentAndCurrent;
