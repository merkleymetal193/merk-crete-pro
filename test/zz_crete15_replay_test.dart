// ignore_for_file: prefer_interpolation_to_compose_strings
// batch: Crete +15 real Dec 11 replay. Runs UNCHANGED on +14 and +15 (public APIs only).
// Real hub rows (read-only SELECT capture) go through the real send path; also dumps what the
// screens and report text show, so +14 and +15 can be diffed field by field.
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/report.dart';
import 'package:merk_field/pickup/hooks.dart';
import 'package:merk_field/pickup/models.dart' as pm;
import 'package:merk_field/pickup/report.dart' as pkr;
import 'package:merk_field/pickup/store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support.dart';

class RealHub extends FakeHub {
  @override
  Future<HubTarget> resolve({String? workOrderId, String woNumber = '', bool requireWorkOrder = true}) async =>
      const HubTarget(companyId: 'f6bfab1e', userId: 'b3b24515', projectId: 'f38e87bc-d881-4d16-8782-09e7024eedfe', workOrderId: '642671e4-aa69-445b-8020-74a7f1d56d93');
}

Map<String, dynamic> hubRow(Map fx, String key) => Map<String, dynamic>.from((fx['tests'] as List).firstWhere((t) => (t['details'] ?? {})['test_key'] == key && t['record_type'] == 'concrete_sample')['details'] as Map);

FieldSample fromHub(Map<String, dynamic> h) {
  final ti = Map<String, dynamic>.from(h['test_info'] as Map);
  final sm = h['sample'] as Map, tm = h['times'] as Map, rs = h['results'] as Map, sp = h['specimens'] as Map;
  const typed = ['general_location', 'weather', 'sampled_by', 'spec_group', 'specimens_storage', 'sampling_method', 'batch_size_yd3', 'cumulative_yd3'];
  return FieldSample.fromJson({
    'id': sm['id'], 'number': sm['number'], 'truck': sm['truck'], 'load': sm['load'], 'placement': sm['placement'],
    'mix': h['mix'], 'mixNickname': (h['mix'] as Map)['nickname'], 'mixRefId': (h['mix'] as Map)['saved_mix_id'],
    'times': {'arrived': tm['arrived'], 'placed': tm['placed'], 'sampled': tm['sampled'], 'cast': tm['cast']},
    'batchedAt': tm['batched'],
    'results': {'ambient': rs['ambient_temp_f'], 'concrete': rs['concrete_temp_f'], 'slump': rs['slump_in'], 'air': rs['air_pct'], 'unitWeight': ''},
    'info': {for (final k in typed) if ((ti[k] ?? '').toString().isNotEmpty) k: ti[k]},
    'specimenSize': sp['size'], 'breaks': sp['breaks'], 'ticketRead': h['ticket_read'], 'mixMaterials': h['mix_materials'],
  });
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => pickupHooks.store = null);
  test('dec11 real day: +14 vs +15 replay', skip: Platform.environment['FX'] == null ? 'needs FX (real hub capture)' : false, () async {
    final fx = jsonDecode(File(Platform.environment['FX']!).readAsStringSync()) as Map;
    final prow = Map<String, dynamic>.from((fx['tests'] as List).firstWhere((t) => t['record_type'] == 'pickup_request' && (t['details'] ?? {})['work_date'] == '2026-12-11')['details'] as Map);
    pm.Pickup realPickup({String? wo, String? id}) {
      final pu = pm.Pickup.fromJson(prow);
      if (wo != null) pu.workOrder = wo;
      if (id != null) pu.id = id;
      return pu;
    }
    final prj = pm.Project.fromJson(Map<String, dynamic>.from(prow['project'] as Map)..['id'] = prow['projectId']);
    final scen = <String, Map<String, dynamic>>{
      'A_day_wo_blank_no_pickup': {'dayWo': '', 'pickups': <pm.Pickup>[]},
      'B_day_wo_typed_no_pickup': {'dayWo': 'WO1-26-31678', 'pickups': <pm.Pickup>[]},
      'C_day_wo_blank_real_pickup': {'dayWo': '', 'pickups': [realPickup()]},
      'D_day_wo_typed_real_pickup': {'dayWo': 'WO1-26-31678', 'pickups': [realPickup()]},
      'E_day_wo_blank_two_conflicting_pickups': {'dayWo': '', 'pickups': [realPickup(), realPickup(wo: 'WO1-26-99999', id: 'second')]},
      'F_day_wo_typed_other_than_pickup': {'dayWo': 'WO1-26-11111', 'pickups': [realPickup()]},
      'G_day_wo_typed_invalid_text_real_pickup': {'dayWo': 'abc', 'pickups': [realPickup()]},
      'H_day_wo_blank_pickup_deleted': {'dayWo': '', 'pickups': [realPickup()..deletedAt = DateTime(2026, 12, 12)]},
      'I_day_wo_blank_typed_field_sample_id_S1': {'dayWo': '', 'pickups': [realPickup()], 'typedId': 'MY-ID-1'},
    };
    final out = <String, dynamic>{};
    for (final e in scen.entries) {
      final hub = RealHub();
      final store = testStore(hub: hub);
      final p = await store.addProject(name: 'State Route 57-60 Confluence Chokepoint Relief Program (Phase II)', number: '230383.1');
      final d = FieldDay(id: 'hp02pc0yav3', date: DateTime(2026, 12, 11), woNumber: e.value['dayWo'] as String, workOrderId: '642671e4-aa69-445b-8020-74a7f1d56d93', contractor: 'WSP LA');
      d.samples.addAll([fromHub(hubRow(fx, 'hp02pfoa1o4')), fromHub(hubRow(fx, 'hp0f9ulwhzh'))]);
      if (e.value['typedId'] != null) d.samples.first.info['field_sample_id'] = e.value['typedId'] as String;
      d.lastSampleNumber = 3;
      p.days.add(d);
      final pickups = (e.value['pickups'] as List).cast<pm.Pickup>();
      pickupHooks.store = PickupStore()..projects = [prj]..pickups = pickups;
      final r = await store.sendDay(d);
      final screens = <String, dynamic>{
        'dayWoLabel': dayWoLabel(d),
        'woShown_day': woShown(d.woNumber),
        for (final s in d.samples) 's' + s.number.toString(): {
          'sampleWo': sampleWo(d, s),
          'testInfoValues': testInfoValues(s, d),
          'effective_field_sample_id': effectiveInfo(s, 'field_sample_id', day: d),
          'report_text': sampleReportText(project: p, day: d, s: s),
        },
      };
      final pickupOut = <String, dynamic>{};
      for (final pu in pickups) {
        try {
          pickupOut[pu.id] = {'report': pkr.buildReport(pickup: pu, project: prj), 'workOrder': pu.workOrder};
        } catch (x) { pickupOut[pu.id] = 'err ' + x.toString(); }
      }
      final pickupWrites = <dynamic>[];
      if (pickups.isNotEmpty) {
        final before = hub.writes.length;
        try { await store.sendPickup(pickups.first, prj); } catch (x) { pickupWrites.add('err ' + x.toString()); }
        for (final w in hub.writes.skip(before)) {
          pickupWrites.add({'recordType': w.recordType, 'testKey': w.testKey, 'sampleId': w.sampleId, 'testDate': w.testDate, 'details': w.details});
        }
      }
      out[e.key] = {
        'outcome': {'sent': r.sent, 'queued': r.queued, 'failed': r.failed, 'err': r.error?.message},
        'writes': [for (final w in hub.writes.take(4)) {'recordType': w.recordType, 'testKey': w.testKey, 'sampleId': w.sampleId, 'testDate': w.testDate, 'details': w.details}],
        'screens': screens,
        'pickups': pickupOut,
        'pickupSendWrites': pickupWrites,
      };
      pickupHooks.store = null;
    }
    File(Platform.environment['OUT']!).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
  });
}
