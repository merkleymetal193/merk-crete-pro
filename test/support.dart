import 'dart:io';

import 'package:merk_field/remote/remote_service.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/voice/voice_engine.dart';

/// In-memory hub with the same de-dupe rule as the real one (one row per
/// company/app/record_type/inspector/test_key).
class FakeHub implements HubGateway {
  bool online = true;

  /// 1.0.0+13: Master records by id and their WO number (only the ones a test sets).
  final woRecords = <String, String>{};
  bool loggedIn = true;
  final rows = <String, HubRecord>{};
  final writes = <HubRecord>[];
  final files = <String>[];
  int inserts = 0, updates = 0;

  @override
  bool get signedIn => loggedIn;

  @override
  Future<HubTarget> resolve({String? workOrderId, String woNumber = '', bool requireWorkOrder = true}) async {
    if (!loggedIn) throw const SendError(SendFail.signIn);
    if (!online) throw const SocketException('Failed host lookup: hub');
    if (requireWorkOrder && woNumber.isEmpty && workOrderId == null) throw const SendError(SendFail.noWorkOrder);
    // 1.0.0+13: a linked record with a different real WO stops the send; a
    // Pending one takes the typed WO.
    final rec = workOrderId == null ? null : woRecords[workOrderId];
    if (rec != null && isValidWo(woNumber)) {
      // 1.0.0+18 r2: like the gateway, a different real WO no longer stops
      // the send (the record keeps its WO).
      if (!isValidWo(rec)) woRecords[workOrderId!] = normalizeWo(woNumber);
    }
    return const HubTarget(companyId: 'co', userId: 'me', projectId: 'proj-1', workOrderId: 'wo-1');
  }

  @override
  Future<String> uploadFile(HubTarget target, String path, HubFile file) async {
    if (!online) throw const SocketException('Failed host lookup: hub');
    files.add(path);
    return 'co/proj-1/$path';
  }

  @override
  Future<void> upsert(HubTarget target, HubRecord record) async {
    if (!online) throw const SocketException('Failed host lookup: hub');
    final f = failNextWith;
    if (f != null) {
      failNextWith = null;
      throw Exception(f);
    }
    final k = '${record.recordType}|${record.testKey}';
    if (rows.containsKey(k)) {
      updates++;
    } else {
      inserts++;
    }
    rows[k] = record;
    writes.add(record);
  }

  final deletes = <String>[];

  /// Next upsert throws this text (e.g. a 502 from the gateway).
  String? failNextWith;

  @override
  Future<void> deleteRows(List<String> testKeys) async {
    if (!loggedIn) throw const SendError(SendFail.signIn);
    if (!online) throw const SocketException('Failed host lookup: hub');
    for (final k in testKeys) {
      deletes.add(k);
      rows.removeWhere((key, _) => key.endsWith('|$k'));
    }
  }

  final fileDeletes = <String>[];

  @override
  Future<void> deleteSampleFiles(String sampleId) async {
    if (!loggedIn) throw const SendError(SendFail.signIn);
    if (!online) throw const SocketException('Failed host lookup: hub');
    fileDeletes.add(sampleId);
    files.removeWhere((f) => f.contains('-$sampleId-'));
  }

  int count(String type) => rows.keys.where((k) => k.startsWith('$type|')).length;
}

FieldStore testStore({FakeHub? hub, Directory? docs}) =>
    FieldStore(hub: hub ?? FakeHub(), documentsDir: docs ?? Directory.systemTemp.createTempSync('crete'), remote: RemoteService(), voice: VoiceEngine());

/// Storyboard demo data (Harbor Blvd Bridge, WO W01-26-31540, 11/28/26).
Future<({FieldProject project, FieldDay day, FieldSample s3})> seedStoryboard(FieldStore store) async {
  DateTime t(int h, int m, [int d = 28]) => DateTime(2026, 11, d, h, m);
  store.mixes = [
    SavedMix(id: 'm1', nickname: 'Deck 4K', createdAt: t(9, 0, 4), fields: {
      'official_name': '4000 PSI 3/4" Pump Mix w/ WR',
      'mix_id': '4SP3410A',
      'supplier': 'Coastal Ready Mix',
      'batch_plant': 'Plant 12',
      'design_strength_psi': '4000',
      'required_strength_psi': '4000',
      'acceptance_age_days': '28',
      'unit_weight_pcf': '145.0',
      'slump_min_in': '3.0',
      'slump_max_in': '5.0',
      'wc_ratio': '0.45',
      'cement_factor': '6.0',
      'materials_text': 'Cement II/V 470 lb · Fly ash 94 lb · 3/4" rock 1750 lb · Sand 1300 lb · Water 254 lb · WR 22 oz',
      'source_date': '10/14/26',
      'revision': 'Rev 2',
      'approval_ref': 'Approved submittal 03 30 00-014',
    }),
    SavedMix(id: 'm2', nickname: 'Footing 3K', createdAt: t(9, 0, 3), fields: {'official_name': '3000 PSI 1" Mix', 'mix_id': '3S1012B'}),
    SavedMix(id: 'm3', nickname: 'Curb & Gutter', createdAt: t(9, 0, 2), fields: {'official_name': '3250 PSI 3/8" Slip Form', 'mix_id': '3SF3800'}),
    SavedMix(id: 'm4', nickname: 'Wall 5K', createdAt: t(9, 0, 1), fields: {'official_name': '5000 PSI 3/4" Mix w/ Fly Ash', 'mix_id': '5FA3415C'}),
  ];
  store.measures = [
    UwMeasure(id: 'u1', name: 'Air meter 7', code: 'AM-07', vom: '0.2500', tare: '8.05'),
    UwMeasure(id: 'u2', name: 'Air meter 12', code: 'AM-12', vom: '0.2500', tare: '8.10'),
    UwMeasure(id: 'u3', name: '1/4 ft³ bucket', code: 'UW-03', vom: '0.2500', tare: '4.20'),
  ];
  final c = FieldProject(id: 'p3', name: 'Canyon Rd Storm Drain', number: '260301.1', createdAt: t(8, 0, 1));
  final b = FieldProject(id: 'p2', name: 'Lincoln Elementary Gym', number: '260388.2', createdAt: t(8, 0, 2));
  final a = FieldProject(id: 'p1', name: 'Harbor Blvd Bridge', number: '260412.1', createdAt: t(8, 0, 3));
  store.projects = [c, b, a];
  FieldSample filler(int n) => FieldSample(id: 'old$n', number: n);
  a.days.add(FieldDay(id: 'd3', date: t(0, 0, 14), woNumber: 'W01-26-30412', samples: [for (var i = 1; i <= 4; i++) filler(i)], createdAt: t(6, 0, 14)));
  a.days.add(FieldDay(id: 'd2', date: t(0, 0, 21), woNumber: 'W01-26-30977', samples: [for (var i = 1; i <= 2; i++) filler(10 + i)..number = i], createdAt: t(6, 0, 21)));
  final day = FieldDay(id: 'd1', date: t(0, 0), woNumber: 'W01-26-31540', contractor: 'Alder Construction', createdAt: t(6, 0));
  day.notes = 'Pump delayed about 20 minutes this morning. Cure box is in the shade at the south abutment.';
  a.days.add(day);
  final m = store.mixes.first;
  FieldSample mk(int n, String truck, String gross) {
    final s = FieldSample(id: 's$n', number: n, truck: truck, createdAt: t(7, n));
    store.applyMixToSample(s, m);
    if (gross.isNotEmpty) {
      s.measureId = 'u1';
      s.tare = '8.05';
      s.vom = '0.2500';
      s.gross = gross;
      s.results[ResultField.slump] = '4.0';
    }
    return s;
  }

  final s1 = mk(1, '27', '44.25');
  final s2 = mk(2, '22', '44.45');
  final s3 = mk(3, '31', '');
  final s4 = mk(4, '33', '44.10');
  s3
    ..load = '6'
    ..placement = 'Deck pour, Sta. 12+40'
    ..batchedAt = t(7, 24);
  s3.info.addAll({
    'ticket': '884512',
    'weather': 'Clear, calm',
    'spec_group': 'Structural concrete',
    'specification': 'Project specs Sec. 03 30 00',
    'general_location': 'Bridge deck, span 2',
    'sampling_location': 'Sta. 12+40, center',
    'sampling_method': 'Chute',
    'sampled_by': 'C. Merkley',
    'slump_cone': 'SC-04',
    'thermometer': 'TH-11',
    'air_meter': 'AM-07',
    'batch_size_yd3': '10.0',
    'cumulative_yd3': '60.0',
    'water_before_gal': '0',
    'water_after_gal': '0',
    'sample_remarks': 'Pump discharge, end of boom.',
    'specimens_storage': 'Cure box, south abutment',
  });
  day.samples.addAll([s1, s2, s3, s4]);
  s1.sentAt = t(8, 30);
  s1.sentHash = s1.contentHash();
  s4.sentAt = t(9, 30);
  s4.sentHash = s4.contentHash();
  return (project: a, day: day, s3: s3);
}

/// Sample 3 filled up to the results frame.
void fillResults(FieldSample s) {
  DateTime t(int h, int m) => DateTime(2026, 11, 28, h, m);
  s.times[TruckTime.arrived] = t(7, 42);
  s.times[TruckTime.placed] = t(7, 51);
  s.times[TruckTime.sampled] = t(7, 55);
  s.times[TruckTime.cast] = t(8, 9);
  s.results[ResultField.ambient] = '58';
  s.results[ResultField.concrete] = '66';
  s.results[ResultField.slump] = '4.5';
  s.results[ResultField.air] = '2.1';
  s.measureId = 'u1';
  s.tare = '8.05';
  s.gross = '44.25';
  s.vom = '0.2500';
}
