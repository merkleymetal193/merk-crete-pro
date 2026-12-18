// 1.0.0+19: Crete Pro pulls Master +20 Pocket Mode spoken sample edits from
// the hub (concrete_temp, air_temp, slump, air_percent, unit_weight, remarks)
// so a re-send from Crete Pro never overwrites them, while newer edits typed
// in Crete Pro win. Fake hubs only, no hub contact.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/hub/hub_merge.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/remote/remote_service.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/voice/voice_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'http_fake_hub.dart';
import 'support.dart';

/// In-memory hub that can also be read back (like the real gateway).
class ReadableHub extends FakeHub implements HubSampleReader {
  int reads = 0;
  bool readFails = false;

  @override
  Future<List<Map<String, dynamic>>> readSampleRows(List<String> testKeys) async {
    reads++;
    if (!online || readFails) throw const SocketException('Failed host lookup: hub');
    return [
      for (final e in rows.entries)
        if (e.value.recordType == 'concrete_sample' && testKeys.contains(e.value.testKey))
          {'test_key': e.value.testKey, 'details': jsonDecode(jsonEncode(e.value.details)), 'updated_at': null},
    ];
  }

  Map<String, dynamic> row(String id) => rows['concrete_sample|$id']!.details;
  Map<String, dynamic>? review(String id) => rows['concrete_sample_review|review-$id']?.details;
}

/// What Master +20 Pocket Mode does to a hub concrete_sample row
/// (mergeCreteSampleDetails in Master lib/pocket_mode.dart).
void masterSpeaks(Map<String, dynamic> d, Map<String, String> updates) {
  final res = Map<String, dynamic>.from(d['results'] as Map);
  final info = Map<String, dynamic>.from(d['test_info'] as Map);
  void put(String rk, String ik, String? v) {
    if (v == null) return;
    res[rk] = v;
    info[ik] = v;
  }

  put('concrete_temp_f', 'concrete_temp_f', updates['concrete_temp']);
  put('ambient_temp_f', 'air_temp_f', updates['air_temp']);
  put('slump_in', 'measured_slump_in', updates['slump']);
  put('air_pct', 'air_content_pct', updates['air_percent']);
  if (updates['unit_weight'] != null) {
    final uw = Map<String, dynamic>.from(res['unit_weight'] as Map);
    uw['unit_weight_pcf'] = updates['unit_weight'];
    res['unit_weight'] = uw;
    info['unit_weight_pcf'] = updates['unit_weight'];
  }
  final n = updates['notes'];
  if (n != null) {
    final cur = '${info['sample_remarks'] ?? ''}'.trim();
    info['sample_remarks'] = cur.isEmpty ? n : '$cur\n$n';
  }
  d['results'] = res;
  d['test_info'] = info;
}

Map<String, String> spokenOnHub(Map<String, dynamic> d) => hubSpokenFields(d);

const allSpoken = {
  'concrete_temp': '71',
  'air_temp': '64',
  'slump': '4.5',
  'air_percent': '5.2',
  'unit_weight': '146.3',
  'notes': 'Retest ok',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(FieldStore, FieldDay, ReadableHub)> setup({ReadableHub? hub}) async {
    final h = hub ?? ReadableHub();
    final dir = Directory.systemTemp.createTempSync('crete19');
    final store = FieldStore(hub: h, documentsDir: dir, remote: RemoteService(), voice: VoiceEngine());
    final p = FieldProject(id: 'p1', name: 'SR 57-60', number: '230383.1');
    store.projects = [p];
    final d = await store.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
    return (store, d, h);
  }

  Future<FieldSample> sentSample(FieldStore s, FieldDay d, {Map<ResultField, String>? results}) async {
    final x = await s.addSample(d);
    x.truck = '31';
    if (results != null) x.results.addAll(results);
    final out = await s.sendSample(x);
    expect(out.sent, 1);
    return x;
  }

  group('1 pull Master spoken fields into the local sample', () {
    test('refresh (retryOutbox) pulls all six spoken fields', () async {
      final (s, d, h) = await setup();
      final x = await sentSample(s, d);
      masterSpeaks(h.row(x.id), allSpoken);
      await s.retryOutbox();
      expect(x.results[ResultField.concrete], '71');
      expect(x.results[ResultField.ambient], '64');
      expect(x.results[ResultField.slump], '4.5');
      expect(x.results[ResultField.air], '5.2');
      expect(x.unitWeightText, '146.3');
      expect(x.unitWeight, 146.3, reason: 'shown on the sample screen');
      expect(effectiveInfo(x, 'sample_remarks', day: d), 'Retest ok');
    });

    test('app load pulls them too', () async {
      final (s, d, h) = await setup();
      final x = await sentSample(s, d);
      masterSpeaks(h.row(x.id), allSpoken);
      await s.save();
      final s2 = FieldStore(hub: h, documentsDir: s.documentsDir, remote: RemoteService(), voice: VoiceEngine());
      await s2.load();
      await s2.pullHubEdits();
      final y = s2.findSample(x.id)!.day.samples.firstWhere((e) => e.id == x.id);
      expect(y.results[ResultField.concrete], '71');
      expect(y.results[ResultField.slump], '4.5');
      expect(y.unitWeightText, '146.3');
    });

    test('blank local field takes the hub value; remarks Master appended come in', () async {
      final (s, d, h) = await setup();
      final x = await sentSample(s, d);
      x.info['sample_remarks'] = 'Cylinders in box';
      await s.sendSample(x);
      masterSpeaks(h.row(x.id), {'notes': 'Retest ok', 'slump': '5'});
      await s.pullHubEdits();
      expect(x.results[ResultField.slump], '5');
      expect(effectiveInfo(x, 'sample_remarks', day: d), 'Cylinders in box\nRetest ok');
    });
  });

  group('2 re-send from Crete Pro keeps Master hub values', () {
    test('sendSample after Master spoke: hub keeps all six', () async {
      final (s, d, h) = await setup();
      final x = await sentSample(s, d);
      masterSpeaks(h.row(x.id), allSpoken);
      x.truck = '32'; // Chris changes something else, then re-sends
      final out = await s.sendSample(x);
      expect(out.sent, 1);
      final got = spokenOnHub(h.row(x.id));
      expect(got['concrete_temp'], '71');
      expect(got['air_temp'], '64');
      expect(got['slump'], '4.5');
      expect(got['air_percent'], '5.2');
      expect(got['unit_weight'], '146.3');
      expect(got['remarks'], 'Retest ok');
      final rv = h.review(x.id)!;
      expect(rv['slump_in'], '4.5');
      expect(rv['unit_weight_pcf'], '146.3');
      expect(rv['concrete_temp_f'], '71');
    });

    test('sendDay re-send keeps Master values', () async {
      final (s, d, h) = await setup();
      final x = await sentSample(s, d);
      masterSpeaks(h.row(x.id), allSpoken);
      x.placement = 'Deck';
      await s.sendDay(d);
      final got = spokenOnHub(h.row(x.id));
      expect(got['slump'], '4.5');
      expect(got['air_percent'], '5.2');
      expect(got['unit_weight'], '146.3');
      expect(got['remarks'], 'Retest ok');
    });

    test('pulled earlier, then Master speaks again before the re-send', () async {
      final (s, d, h) = await setup();
      final x = await sentSample(s, d);
      masterSpeaks(h.row(x.id), {'slump': '4'});
      await s.pullHubEdits();
      masterSpeaks(h.row(x.id), {'slump': '6', 'concrete_temp': '70'});
      x.truck = '33';
      await s.sendSample(x);
      expect(spokenOnHub(h.row(x.id))['slump'], '6');
      expect(x.results[ResultField.slump], '6');
      expect(spokenOnHub(h.row(x.id))['concrete_temp'], '70');
    });
  });

  group('3 newer local edits in Crete Pro win', () {
    test('local edit after the pull beats an older hub value', () async {
      final (s, d, h) = await setup();
      final x = await sentSample(s, d, results: {ResultField.slump: '4'});
      masterSpeaks(h.row(x.id), {'slump': '4.5', 'air_percent': '5'});
      await s.pullHubEdits();
      expect(x.results[ResultField.slump], '4.5');
      x.results[ResultField.slump] = '5.25'; // typed in Crete afterwards
      await s.pullHubEdits();
      expect(x.results[ResultField.slump], '5.25');
      await s.sendSample(x);
      expect(spokenOnHub(h.row(x.id))['slump'], '5.25');
      expect(spokenOnHub(h.row(x.id))['air_percent'], '5');
    });

    test('local edit not yet sent: local wins on send', () async {
      final (s, d, h) = await setup();
      final x = await sentSample(s, d, results: {ResultField.concrete: '70'});
      x.results[ResultField.concrete] = '75';
      await s.sendSample(x);
      expect(spokenOnHub(h.row(x.id))['concrete_temp'], '75');
    });

    test('local clear of a pulled value is kept', () async {
      final (s, d, h) = await setup();
      final x = await sentSample(s, d);
      masterSpeaks(h.row(x.id), {'air_percent': '5.2'});
      await s.pullHubEdits();
      x.results[ResultField.air] = '';
      await s.pullHubEdits();
      expect(x.results[ResultField.air], '');
    });
  });

  group('4 unit weight', () {
    test('hub unit weight kept when gross/tare blank: display and re-send', () async {
      final (s, d, h) = await setup();
      final x = await sentSample(s, d);
      masterSpeaks(h.row(x.id), {'unit_weight': '146.3'});
      await s.pullHubEdits();
      expect(x.unitWeightText, '146.3');
      expect(sampleRowSubtitle(x), contains('146.3 pcf'));
      x.truck = '40';
      await s.sendSample(x);
      expect(spokenOnHub(h.row(x.id))['unit_weight'], '146.3');
      expect(h.review(x.id)!['unit_weight_pcf'], '146.3');
      // survives a restart
      await s.save();
      final s2 = FieldStore(hub: ReadableHub()..online = false, documentsDir: s.documentsDir, remote: RemoteService(), voice: VoiceEngine());
      await s2.load();
      expect(s2.findSample(x.id)!.day.samples.firstWhere((e) => e.id == x.id).unitWeightText, '146.3');
    });

    test('Chris enters gross/tare locally: Crete calculated unit weight wins', () async {
      final (s, d, h) = await setup();
      final x = await sentSample(s, d);
      masterSpeaks(h.row(x.id), {'unit_weight': '146.3'});
      await s.pullHubEdits();
      expect(x.unitWeightText, '146.3');
      x
        ..tare = '7.5'
        ..gross = '44.1'
        ..vom = '0.25';
      expect(x.unitWeightText, '146.4');
      await s.sendSample(x);
      expect(spokenOnHub(h.row(x.id))['unit_weight'], '146.4');
      expect(x.hubUnitWeight, '');
    });

    test('sample already calculated in Crete is not replaced by the hub', () async {
      final (s, d, h) = await setup();
      final x = await s.addSample(d);
      x
        ..truck = '31'
        ..tare = '7.5'
        ..gross = '44.1'
        ..vom = '0.25';
      await s.sendSample(x);
      masterSpeaks(h.row(x.id), {'unit_weight': '140'});
      await s.pullHubEdits();
      expect(x.unitWeightText, '146.4');
    });
  });

  group('5 offline / missing hub row safety', () {
    test('offline: pull does nothing, send queues as before, local kept', () async {
      final (s, d, h) = await setup();
      final x = await sentSample(s, d, results: {ResultField.slump: '4'});
      h.online = false;
      await s.pullHubEdits();
      await s.retryOutbox();
      expect(x.results[ResultField.slump], '4');
      x.results[ResultField.slump] = '4.5';
      final out = await s.sendSample(x);
      expect(out.queued, 1);
      expect(x.results[ResultField.slump], '4.5');
    });

    test('hub read fails: send still goes', () async {
      final (s, d, h) = await setup();
      final x = await sentSample(s, d, results: {ResultField.slump: '4'});
      h.readFails = true;
      x.truck = '99';
      final out = await s.sendSample(x);
      expect(out.sent, 1);
      expect(h.row(x.id)['sample'], isA<Map>());
    });

    test('no matching hub row: nothing changes', () async {
      final (s, d, h) = await setup();
      final x = await sentSample(s, d, results: {ResultField.slump: '4'});
      h.rows.remove('concrete_sample|${x.id}');
      await s.pullHubEdits();
      expect(x.results[ResultField.slump], '4');
    });

    test('hub without read support (old fake) behaves as +18', () async {
      final h = FakeHub();
      final dir = Directory.systemTemp.createTempSync('crete19f');
      final s = FieldStore(hub: h, documentsDir: dir, remote: RemoteService(), voice: VoiceEngine());
      final p = FieldProject(id: 'p1', name: 'SR 57-60', number: '230383.1');
      s.projects = [p];
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final x = await s.addSample(d);
      x.results[ResultField.slump] = '4';
      expect((await s.sendSample(x)).sent, 1);
      await s.pullHubEdits();
      expect(s.hubMerge, isEmpty);
    });
  });

  group('real gateway read (HttpFakeHub)', () {
    test('SupabaseHubGateway reads its own sample row by test_key', () async {
      final hub = HttpFakeHub()..workOrders = [];
      final c = hub.newClient();
      await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
      final g = SupabaseHubGateway(client: c);
      final dir = Directory.systemTemp.createTempSync('crete19g');
      final s = FieldStore(hub: g, documentsDir: dir, remote: RemoteService(), voice: VoiceEngine());
      final p = FieldProject(id: 'p1', name: 'SR 57-60', number: '230383.1');
      s.projects = [p];
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final x = await s.addSample(d);
      x.truck = '31';
      expect((await s.sendSample(x)).sent, 1);
      final rows = await g.readSampleRows([x.id, 'nope']);
      expect(rows, hasLength(1));
      expect(rows.single['test_key'], x.id);
    });
  });
}
