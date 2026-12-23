// Build 2 regression checks: Baily's audit findings (H1-H2, M1-M5, L1-L5,
// L7, L8, L11), delete-from-hub, yield from real tickets, cylinders photo.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/remote/remote_hardware.dart';
import 'package:merk_field/remote/remote_service.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/hub/ticket_reader.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/report.dart';
import 'package:merk_field/screens/day_screen.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/voice/voice_parse.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

class _Hw extends RemoteHardware {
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

class WoHub extends FakeHub {
  bool woMissing = false;
  @override
  Future<HubTarget> resolve({String? workOrderId, String woNumber = '', bool requireWorkOrder = true}) async {
    if (woMissing) throw const SendError(SendFail.noWorkOrder);
    return super.resolve(workOrderId: workOrderId, woNumber: woNumber, requireWorkOrder: requireWorkOrder);
  }
}

Map<String, dynamic> fx(String n) => jsonDecode(File('test/fixtures/$n.json').readAsStringSync()) as Map<String, dynamic>;

Future<({FieldStore store, FakeHub hub, FieldDay day})> fresh({FakeHub? hub}) async {
  final h = hub ?? FakeHub();
  final store = testStore(hub: h);
  final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
  final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'W01-26-31540');
  return (store: store, hub: h, day: d);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('H1 an untouched New Sample (copied Test Info / mix only) is never sent', () async {
    final f = await fresh();
    final s1 = await f.store.addSample(f.day);
    s1.truck = '31';
    s1.info['weather'] = 'Clear';
    s1.mix = {'mix_id': '4SP3410A'};
    final s2 = await f.store.addSample(f.day);
    expect(s2.info['weather'], 'Clear', reason: 'still carried over for convenience');
    expect(s2.mix['mix_id'], '4SP3410A');
    expect(s2.hasAnyData, isFalse);
    final r = await f.store.sendDay(f.day);
    expect(r.sent, 1);
    expect(f.hub.count('concrete_sample'), 1);
    expect(f.hub.count('concrete_sample_review'), 1);
    // Typing over a carried value, or any reading, makes it real data.
    s2.info['weather'] = 'Windy';
    expect(s2.hasAnyData, isTrue);
    // survives a restart
    final again = FieldSample.fromJson(jsonDecode(jsonEncode(s2.toJson())) as Map<String, dynamic>)..info['weather'] = 'Clear';
    expect(again.hasAnyData, isFalse);
  });

  test('H2 the mix design photo and materials reach the hub', () async {
    final f = await fresh();
    final rel = await f.store.savePhoto(Uint8List.fromList(List.filled(64, 7)), 'mix_design.jpg');
    final m = SavedMix(id: 'm1', nickname: 'Deck 4K', fields: {'mix_id': '4SP3410A'}, materials: fx('concrete_mix_design')['materials'] as List, photoPath: rel, sourceFile: 'mix.pdf');
    f.store.mixes.add(m);
    final s = await f.store.addSample(f.day);
    f.store.applyMixToSample(s, m);
    s.truck = '31';
    await f.store.sendSample(s);
    final full = f.hub.rows['concrete_sample|${s.id}']!.details;
    expect((full['photos'] as Map).containsKey('mix_design'), isTrue);
    expect((full['mix_materials'] as List), isNotEmpty);
    expect(f.hub.files.any((x) => x.endsWith('-mix_design.jpg')), isTrue);
    // persists on the saved mix
    expect(SavedMix.fromJson(jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>).photoPath, rel);
  });

  test('M1 offline wording is exactly "Saved, will send when signal returns."', () async {
    expect(const SendError(SendFail.offline).message, 'Saved, will send when signal returns.');
    final f = await fresh();
    final s = await f.store.addSample(f.day);
    s.truck = '1';
    f.hub.online = false;
    final r = await f.store.sendSample(s);
    expect(sendBanner(r), 'Saved, will send when signal returns.');
  });

  test('M2 retry never drops an item whose WO is not in Master; it is flagged', () async {
    final hub = WoHub();
    final f = await fresh(hub: hub);
    final s = await f.store.addSample(f.day);
    s.truck = '1';
    hub.online = false;
    await f.store.sendSample(s);
    expect(f.store.outbox.length, 1);
    hub.online = true;
    hub.woMissing = true;
    await f.store.retryOutbox();
    expect(f.store.outbox.length, 1);
    expect(f.store.needsWorkOrder('sample', s.id), isTrue);
    hub.woMissing = false;
    await f.store.retryOutbox();
    expect(f.store.outbox, isEmpty);
    expect(s.sentAt, isNotNull);
  });

  test('M3 (1.0.0+13) a new sample takes the lowest open number after a permanent delete', () async {
    final f = await fresh();
    await f.store.addSample(f.day);
    final s2 = await f.store.addSample(f.day);
    final id2 = effectiveInfo(s2, 'field_sample_id', day: f.day);
    await f.store.deleteSample(f.day, s2);
    final s3 = await f.store.addSample(f.day);
    expect(id2, '2'); // +22 (Chris OK, Dec 23): plain sample number
    expect(effectiveInfo(s3, 'field_sample_id', day: f.day), '2'); // +22 (Chris OK, Dec 23): plain sample number
    final back = FieldDay.fromJson(jsonDecode(jsonEncode(f.day.toJson())) as Map<String, dynamic>);
    expect(back.nextSampleNumber, 3);
  });

  test('M4 voice: hundreds, halves, quarters; two separate numbers are not joined', () {
    expect(parseSpokenNumber('a hundred and five'), '105');
    expect(parseSpokenNumber('one hundred and five'), '105');
    expect(parseSpokenNumber('four and a half'), '4.5');
    expect(parseSpokenNumber('three quarters'), '0.75');
    expect(parseSpokenNumber('four and a quarter'), '4.25');
    expect(parseSpokenNumber('four and three quarters'), '4.75');
    expect(parseSpokenNumber('temp 65 4'), isNull);
    // unchanged rules
    expect(parseSpokenNumber('o point four five'), '0.45');
    expect(parseSpokenNumber('forty four point o five'), '44.05');
    expect(parseSpokenNumber('one hundred forty four point eight'), '144.8');
    expect(parseSpokenNumber('concrete 1 0 5'), '105');
    expect(parseSpokenNumber('seventy two degrees'), '72');
  });

  test('M5 5xx / gateway errors are retried (queued), not refused', () async {
    for (final t in ['PostgrestException(message: Bad Gateway, code: 502)', 'HTTP 503 Service Unavailable', 'upstream connect error', 'Gateway Timeout 504']) {
      expect(classifyError(Exception(t)).reason, SendFail.offline, reason: t);
    }
    expect(classifyError(Exception('duplicate key value violates unique constraint')).reason, SendFail.refused);
    final f = await fresh();
    final s = await f.store.addSample(f.day);
    s.truck = '1';
    f.hub.failNextWith = '502 Bad Gateway';
    final r = await f.store.sendSample(s);
    expect(r.queued, 1);
    expect(f.store.outbox.length, 1);
    await f.store.retryOutbox();
    expect(f.store.outbox, isEmpty);
    expect(f.hub.count('concrete_sample'), 1);
  });

  test('L1 a queued Bluetooth remote click re-stamps at the real press time; L2 all-stamped feedback', () async {
    final hw = _Hw();
    final remote = RemoteService(hardware: hw);
    await remote.start(savedId: 'b1');
    remote.status = RemoteStatus.ready;
    final s = FieldSample(id: 'x', number: 1);
    DateTime? provisional;
    remote.onDownStamp = () {
      provisional = DateTime.now();
      s.times[TruckTime.arrived] = provisional;
      return true;
    };
    remote.onCancelDown = () => s.times[TruckTime.arrived] = null;
    remote.onClick = (age) => s.times[TruckTime.arrived] = DateTime.now().subtract(Duration(milliseconds: age));
    await Future<void>.delayed(const Duration(milliseconds: RemoteService.reconnectQuietMs + 50));
    hw.events.onDown!();
    hw.events.onPress(const RemotePress(isHold: false, isSingleClick: true, wasQueued: true, clickAgeMs: 2000));
    final stamped = s.times[TruckTime.arrived]!;
    expect(provisional!.difference(stamped).inMilliseconds, greaterThan(1500));

    var told = 0;
    remote.onDownStamp = () => false; // all four already stamped
    remote.onNothingStamped = () => told++;
    await Future<void>.delayed(const Duration(milliseconds: 2600));
    hw.events.onDown!();
    hw.events.onPress(const RemotePress(isHold: false, isSingleClick: true));
    expect(told, 1);
  });

  test('L3 day banner shows partial results and a notes-only send', () {
    expect(sendBanner(const SendOutcome(sent: 0, notesSent: true)), 'Sent Day Notes to Master.');
    expect(sendBanner(const SendOutcome(sent: 2, failed: 1, error: SendError(SendFail.refused))), "Sent 2 samples to Master. Master didn't accept it. Try again.");
    expect(sendBanner(const SendOutcome(sent: 1, queued: 2, error: SendError(SendFail.offline))), 'Sent 1 sample to Master. Saved, will send when signal returns.');
    expect(sendBanner(const SendOutcome(sent: 1)), 'Sent to Master.');
  });

  test('L4 Day Notes change check uses a stable content hash', () {
    expect(FieldStore.notesHash('Pump delayed'), contentHashOf('Pump delayed'));
    expect(FieldStore.notesHash('Pump delayed'), FieldStore.notesHash('Pump delayed'));
    expect(FieldStore.notesHash('a'), isNot(FieldStore.notesHash('b')));
  });

  test('L5 unchanged photos are not uploaded again on a resend', () async {
    final f = await fresh();
    final s = await f.store.addSample(f.day);
    s.truck = '31';
    final rel = await f.store.savePhoto(Uint8List.fromList(List.filled(32, 1)), 'truck_ticket.jpg');
    s.photos.add(FieldPhoto(id: 'p1', kind: 'truck_ticket', path: rel));
    await f.store.sendSample(s);
    expect(f.hub.files.length, 1);
    s.pickupConfirmedAt = DateTime(2026, 11, 28, 9, 14);
    await f.store.sendSample(s);
    expect(f.hub.files.length, 1);
    expect((f.hub.rows['concrete_sample|${s.id}']!.details['photos'] as Map)['truck_ticket'], isNotEmpty);
  });

  test('L7 the Review row is vital only: no nickname, no photo paths', () async {
    final store = testStore();
    final seed = await seedStoryboard(store);
    fillResults(seed.s3);
    final r = sampleReviewDetails(project: seed.project, day: seed.day, s: seed.s3);
    expect(r['mix'], '4SP3410A · 4000 PSI 3/4" Pump Mix w/ WR');
    expect(r.containsKey('photos'), isFalse);
    expect(jsonEncode(r).contains('Deck 4K'), isFalse);
  });

  test('GB-64 the Review row carries plant name and plant location, never water or w/cm', () async {
    final store = testStore();
    final seed = await seedStoryboard(store);
    fillResults(seed.s3);
    seed.s3.ticketRead = {
      'fields': {'batch_plant': 'Plant 12', 'plant_location': '1200 Quarry Rd, Mesa AZ'}
    };
    final r = sampleReviewDetails(project: seed.project, day: seed.day, s: seed.s3);
    expect(r['plant_name'], 'Plant 12');
    expect(r['plant_location'], '1200 Quarry Rd, Mesa AZ');
    for (final k in ['wc_ratio', 'water_before_gal', 'water_after_gal', 'site_water_gal', 'moisture_water_gal']) {
      expect(r.containsKey(k), isFalse, reason: k);
    }
    seed.s3.ticketRead = {'fields': {'batch_plant': 'Plant 12'}};
    seed.s3.mix.remove('plant_location');
    final r2 = sampleReviewDetails(project: seed.project, day: seed.day, s: seed.s3);
    expect(r2['plant_location'], '', reason: 'no location printed: left blank, never guessed');
  });

  test('L8 Test Info unit weight always matches the Sample page', () async {
    final s = FieldSample(id: 'x', number: 1)
      ..tare = '8.05'
      ..gross = '44.25'
      ..vom = '0.2500';
    final d = FieldDay(id: 'd', date: DateTime(2026, 11, 28));
    s.info['unit_weight_pcf'] = '150.0';
    expect(effectiveInfo(s, 'unit_weight_pcf', day: d), '144.8');
  });

  test('L11 Android: speech and TTS queries; no iPhone-only wording', () {
    final m = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(m.contains('android.speech.RecognitionService'), isTrue);
    expect(m.contains('android.intent.action.TTS_SERVICE'), isTrue);
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final t = f.readAsStringSync();
      expect(RegExp(r"'[^'\n]*iPhone[^'\n]*'").hasMatch(t), isFalse, reason: f.path);
    }
  });

  group('Delete Sample removes its hub rows', () {
    test('online: full row and Review row are deleted', () async {
      final f = await fresh();
      final s = await f.store.addSample(f.day);
      s.truck = '31';
      await f.store.sendSample(s);
      expect(f.hub.count('concrete_sample'), 1);
      final r = await f.store.deleteSample(f.day, s);
      expect(r.sent, 1);
      expect(f.hub.count('concrete_sample'), 0);
      expect(f.hub.count('concrete_sample_review'), 0);
      expect(f.hub.deletes, containsAll([s.id, 'review-${s.id}']));
      expect(f.store.outbox, isEmpty);
    });

    test('offline: queued, survives restart, retried without errors (twice is fine)', () async {
      final f = await fresh();
      final s = await f.store.addSample(f.day);
      s.truck = '31';
      await f.store.sendSample(s);
      f.hub.online = false;
      final r = await f.store.deleteSample(f.day, s);
      expect(r.queued, 1);
      expect(f.day.samples, isEmpty);
      expect(f.store.outbox.single.kind, 'delete');
      // restart
      final store2 = FieldStore(hub: f.hub, documentsDir: f.store.documentsDir);
      await store2.load();
      expect(store2.outbox.single.kind, 'delete');
      f.hub.online = true;
      expect(await store2.retryOutbox(), 1);
      expect(f.hub.count('concrete_sample'), 0);
      expect(f.hub.count('concrete_sample_review'), 0);
      expect(store2.outbox, isEmpty);
      // a lost response means the delete runs again: no error, nothing left
      await f.hub.deleteRows(FieldStore.sampleTestKeys(s.id));
      expect(f.hub.count('concrete_sample'), 0);
    });

    test('a never-sent sample needs no hub call', () async {
      final f = await fresh();
      final s = await f.store.addSample(f.day);
      f.hub.online = false;
      final r = await f.store.deleteSample(f.day, s);
      expect(r.ok, isTrue);
      expect(f.store.outbox, isEmpty);
    });
  });

  group('Yield from real truck tickets (read-ticket v10)', () {
    test('National Ready Mixed 274634 (control 273983): batch weight, yield, relative yield', () {
      for (final n in ['national_273983_a', 'national_273983_b']) {
        final t = fx('real/$n');
        // 11800+11640+2560+5390+1790 lb + 219 gal water x 8.33; TYPEA floz left out
        expect(ticketBatchWeightLb(t), closeTo(35004.27, 0.01), reason: n);
        final s = FieldSample(id: 'x', number: 1)
          ..tare = '8.05'
          ..vom = '0.2500'
          ..gross = '44.25'; // 144.8 pcf
        applyTicketToSample(s, t, dayDate: DateTime(2026, 11, 25));
        final d = FieldDay(id: 'd', date: DateTime(2026, 11, 25));
        expect(effectiveInfo(s, 'ticket', day: d), '274634');
        expect(s.truck, '20054');
        expect(s.load, '1');
        expect(effectiveInfo(s, 'batch_size_yd3', day: d), '9');
        expect(effectiveInfo(s, 'batch_weight_lb', day: d), '35004');
        // 35004.27 / 144.8 / 27 = 8.95 yd3 ; / 9 = 0.99
        expect(effectiveInfo(s, 'yield_yd3', day: d), '8.95');
        expect(effectiveInfo(s, 'relative_yield', day: d), '0.99');
        // both stay editable
        setInfo(s, 'yield_yd3', '9.10');
        expect(effectiveInfo(s, 'yield_yd3', day: d), '9.10');
        expect(effectiveInfo(s, 'relative_yield', day: d), '1.01');
        setInfo(s, 'relative_yield', '1.00');
        expect(effectiveInfo(s, 'relative_yield', day: d), '1.00');
      }
    });

    test('Catalina Pacific 2168286: admixtures in oz are not added as pounds', () {
      final t = fx('real/catalina_2168286');
      // 4470+1530+14960+3360+15360 lb + 218 gal x 8.33
      expect(ticketBatchWeightLb(t), closeTo(41495.94, 0.01));
      final s = FieldSample(id: 'x', number: 1)
        ..tare = '8.05'
        ..vom = '0.2500'
        ..gross = '45.30'; // 149.0 pcf
      applyTicketToSample(s, t, dayDate: DateTime(2026, 11, 21));
      final d = FieldDay(id: 'd', date: DateTime(2026, 11, 21));
      expect(effectiveInfo(s, 'ticket', day: d), '2168286');
      expect(effectiveInfo(s, 'batch_size_yd3', day: d), '10');
      expect(effectiveInfo(s, 'cumulative_yd3', day: d), '1700');
      expect(effectiveInfo(s, 'plant', day: d), 'Alameda Plant');
      // 41495.94 / 149.0 / 27 = 10.31 ; / 10 = 1.03
      expect(effectiveInfo(s, 'yield_yd3', day: d), '10.31');
      expect(effectiveInfo(s, 'relative_yield', day: d), '1.03');
    });

    test('a printed total batch weight wins; water added before the test counts', () {
      final t = fx('concrete_ticket_total');
      expect(ticketBatchWeightLb(t), 38545);
      final s = FieldSample(id: 'x', number: 1)
        ..tare = '8.05'
        ..vom = '0.2500'
        ..gross = '44.25';
      applyTicketToSample(s, t, dayDate: DateTime(2026, 11, 28));
      final d = FieldDay(id: 'd', date: DateTime(2026, 11, 28));
      expect(effectiveInfo(s, 'yield_yd3', day: d), (38545 / s.unitWeight! / 27).toStringAsFixed(2));
      s.info['water_before_gal'] = '10';
      expect(effectiveInfo(s, 'yield_yd3', day: d), ((38545 + 83.3) / s.unitWeight! / 27).toStringAsFixed(2));
    });

    test('missing weights or water: yield stays blank (never guessed)', () {
      final s = FieldSample(id: 'x', number: 1)
        ..tare = '8.05'
        ..vom = '0.2500'
        ..gross = '44.25';
      final d = FieldDay(id: 'd', date: DateTime(2026, 11, 28));
      expect(effectiveInfo(s, 'yield_yd3', day: d), '');
      applyTicketToSample(s, fx('concrete_ticket'), dayDate: DateTime(2026, 11, 28)); // water weight not printed
      expect(effectiveInfo(s, 'yield_yd3', day: d), '');
    });
  });

  test('Cylinders photo (storyboard 26) is uploaded with the sample', () async {
    final f = await fresh();
    final s = await f.store.addSample(f.day);
    final rel = await f.store.savePhoto(Uint8List.fromList(List.filled(40, 3)), 'cylinders.jpg');
    s.photos.add(FieldPhoto(id: 'c1', kind: 'cylinders', path: rel));
    expect(s.hasAnyData, isTrue);
    await f.store.sendSample(s);
    expect((f.hub.rows['concrete_sample|${s.id}']!.details['photos'] as Map)['cylinders'], isNotEmpty);
    expect(f.hub.files.any((x) => x.endsWith('-cylinders.jpg')), isTrue);
  });
}
