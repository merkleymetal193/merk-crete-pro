// 1.0.0+15 (batch): mix shown once; pickup WO fallback on the SEND path only.
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/hooks.dart';
import 'package:merk_field/pickup/models.dart' as pm;
import 'package:merk_field/pickup/store.dart';
import 'package:merk_field/report.dart';
import 'package:merk_field/send_wo.dart';
import 'package:merk_field/test_info.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => pickupHooks.store = null);

  Future<(FieldProject, FieldDay, FieldSample)> setup({String dayWo = '', String id = 'RRM20034', String name = 'RRM20034', String nick = '57/60 night CT'}) async {
    final store = testStore();
    final p = await store.addProject(name: 'SR 57-60', number: '230383.1');
    final d = FieldDay(id: 'day1', date: DateTime(2026, 12, 11), woNumber: dayWo);
    p.days.add(d);
    final s = await store.addSample(d);
    s.mix = {if (id.isNotEmpty) 'mix_id': id, if (name.isNotEmpty) 'official_name': name};
    s.mixNickname = nick;
    return (p, d, s);
  }

  pm.Pickup pickup(String wo, {String id = 'pk1', String dayId = 'day1', bool deleted = false}) =>
      pm.Pickup(id: id, projectId: 'pp', title: 'Pickup 1', date: DateTime(2026, 12, 11), createdAt: DateTime(2026, 12, 12))
        ..workOrder = wo
        ..dayId = dayId
        ..deletedAt = deleted ? DateTime(2026, 12, 12) : null;

  group('1a/1b mix', () {
    test('same ID and name (any case) shows the ID once; blank name shows the ID; real difference keeps both', () async {
      for (final c in [('RRM20034', 'RRM20034', 'RRM20034'), ('RRM20034', 'rrm20034', 'RRM20034'), ('RRM20034', '', 'RRM20034'), ('4SP3410A', '4000 PSI Pump Mix', '4SP3410A · 4000 PSI Pump Mix')]) {
        final (p, d, s) = await setup(id: c.$1, name: c.$2);
        expect(effectiveInfo(s, 'mix', day: d), c.$3, reason: '$c test info');
        expect(sampleReviewDetails(project: p, day: d, s: s)['mix'], c.$3, reason: '$c review');
        expect(sampleHubDetails(project: p, day: d, s: s)['test_info']['mix'], c.$3, reason: '$c hub');
      }
    });
    test('typed Mix text and name-only mixes are untouched', () async {
      final (_, d, s) = await setup(id: '', name: 'Pump Mix');
      expect(effectiveInfo(s, 'mix', day: d), 'Pump Mix');
    });
  });

  group('4 pickup WO on the send path only', () {
    test('day WO blank + one pickup WO: sent fields use it; screens and sampleWo stay as +14', () async {
      final (p, d, s) = await setup();
      pickupHooks.store = PickupStore()..pickups = [pickup('wo1-26-31678')];
      final hub = sampleHubDetails(project: p, day: d, s: s);
      expect(hub['work_order_number'], 'WO1-26-31678');
      expect(hub['sample']['field_sample_id'], '1'); // +22 (Chris, Dec 23): plain sample number
      expect(hub['test_info']['field_sample_id'], '1'); // +22
      final rev = sampleReviewDetails(project: p, day: d, s: s);
      expect(rev['work_order_number'], 'WO1-26-31678');
      expect(rev['field_sample_id'], '1'); // +22
      expect(sendFieldSampleId(d, s), '1'); // +22
      // unchanged on screen / report text
      expect(sampleWo(d, s), '');
      expect(effectiveInfo(s, 'field_sample_id', day: d), '1'); // +22: sample number, no WO needed
      expect(dayWoLabel(d), 'Pending');
      expect(hub['report_text'], contains('Field sample ID: 1\n')); // +22
      expect(hub['report_text'], isNot(contains('WO1-26-31678')));
    });
    test('never overrides typed text: day WO typed (even invalid), sample WO typed, typed field sample ID', () async {
      for (final w in ['WO1-26-11111', 'abc']) {
        final (p, d, s) = await setup(dayWo: w);
        pickupHooks.store = PickupStore()..pickups = [pickup('WO1-26-31678')];
        final h = sampleHubDetails(project: p, day: d, s: s);
        expect(h['work_order_number'], sampleWo(d, s), reason: w);
        expect(h['sample']['field_sample_id'], effectiveInfo(s, 'field_sample_id', day: d), reason: w);
      }
      final (p, d, s) = await setup();
      pickupHooks.store = PickupStore()..pickups = [pickup('WO1-26-31678')];
      s.info['field_sample_id'] = 'MY-ID';
      expect(sampleHubDetails(project: p, day: d, s: s)['sample']['field_sample_id'], 'MY-ID');
      s.info.remove('field_sample_id');
      s.woNumber = 'xyz';
      expect(sampleHubDetails(project: p, day: d, s: s)['work_order_number'], '');
    });
    test('conflicting WOs, deleted pickups, other days, and no pickup: stay blank as in +14', () async {
      final (p, d, s) = await setup();
      pickupHooks.store = PickupStore()..pickups = [pickup('WO1-26-31678'), pickup('WO1-26-99999', id: 'pk2')];
      expect(sampleHubDetails(project: p, day: d, s: s)['work_order_number'], '');
      pickupHooks.store = PickupStore()..pickups = [pickup('WO1-26-31678', deleted: true)];
      expect(sampleHubDetails(project: p, day: d, s: s)['work_order_number'], '');
      pickupHooks.store = PickupStore()..pickups = [pickup('WO1-26-31678', dayId: 'other')];
      expect(sampleHubDetails(project: p, day: d, s: s)['work_order_number'], '');
      pickupHooks.store = PickupStore()..pickups = [pickup('Pending')];
      expect(sampleHubDetails(project: p, day: d, s: s)['sample']['field_sample_id'], '1'); // +22
      pickupHooks.store = null;
      expect(sampleHubDetails(project: p, day: d, s: s)['work_order_number'], '');
    });
    test('two pickups with the SAME WO count as one', () async {
      final (_, d, _) = await setup();
      pickupHooks.store = PickupStore()..pickups = [pickup('WO1-26-31678'), pickup('wo1-26-31678', id: 'pk2')];
      expect(dayPickupWo(d), 'WO1-26-31678');
    });
  });
}
