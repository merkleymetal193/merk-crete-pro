// 1.0.0+21: Test specimens (cylinder count + break schedule) auto-filled from
// the linked Hub work order (details.material_test_requests, else
// work_instructions). Fake hubs only; nothing touches the live Hub.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/mix_designs.dart';
import 'package:merk_field/hub/wo_specimens.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

const wo122226095 = 'wo-122226-095';

/// Tonight's SR 57/60 work order 122226-095, shaped as the live Hub payload
/// was described (IR #782 2:00 PM pour RRM23043, IR #781 11:00 PM pour
/// RRM20034). Both requests: 4 cylinders, 2 at 28 days, 2 hold.
Map<String, dynamic> tonight() => jsonDecode(jsonEncode({
      'id': wo122226095,
      'wo_number': '122226-095',
      'work_instructions':
          'IR# 782\nSeparation - Frame 1 Span 3, 2:00 PM; Mix No. RRM23043; total cylinders 4: 2 cylinders 28 days, 2 cylinders hold; slump 8"\n'
          'IR# 781\nSeparation - Frame 1 Span 3, 11:00 PM; Mix No. RRM20034; total cylinders 4: 2 cylinders 28 days, 2 cylinders hold; slump 4"',
      'details': {
        'dispatch_number': '122226-095',
        'material_test_requests': [
          {
            'ir_number': '782',
            'mix_no': 'RRM23043',
            'total_cylinders': 4,
            'cylinder_break_schedule': '2 at 28 days; 2 hold',
            'remarks': '2 cylinders 28 days, 2 cylinders hold. Contact Javi @ 562-235-2546',
            'slump': '8"',
            'pour_notification': {'pouring_method': 'Tailgate', 'location': 'Separation - Frame 1 Span 3', 'mix_design_no': 'RRM23043'},
          },
          {
            'ir_number': '781',
            'mix_no': 'RRM20034',
            'total_cylinders': 4,
            'cylinder_break_schedule': '2 at 28 days; 2 hold',
            'remarks': '2 cylinders 28 days, 2 cylinders hold. Contact Michael @ 714 -548-8903 or Javi @ 562-235-2546',
            'slump': '4"',
            'pour_notification': {'pouring_method': 'Tailgate', 'location': 'Separation - Frame 1 Span 3', 'mix_design_no': 'RRM20034'},
          },
        ],
      },
    })) as Map<String, dynamic>;

Map<String, dynamic> woWith(List<Map<String, dynamic>> reqs, {String wi = ''}) => {
      'id': wo122226095,
      'work_instructions': wi,
      'details': {'material_test_requests': reqs},
    };

class SpecHub extends FakeHub implements HubMixDesigns, HubWorkOrderSpecimens {
  final woRows = <String, Map<String, dynamic>>{};
  int reads = 0;

  @override
  Future<List<Map<String, dynamic>>> readMixDesigns(List<String> projectIds) async => [];

  @override
  Future<String?> projectOfWorkOrder(String workOrderId) async => null;

  @override
  Future<String?> pushMixDesign(String projectId, Map<String, dynamic> row, {List<String> workOrderIds = const []}) async => null;

  @override
  Future<List<Map<String, dynamic>>> readWorkOrderSpecimens(List<String> workOrderIds) async {
    reads++;
    if (!online) throw const SocketException('Failed host lookup: hub');
    return [for (final id in workOrderIds) if (woRows[id] != null) jsonDecode(jsonEncode(woRows[id])) as Map<String, dynamic>];
  }
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 80));

const four = ['28', '28', 'H', 'H'];
const def = ['7', '28', '28', '28', 'H'];

Future<(FieldStore, FieldProject, FieldDay)> linkedDay(SpecHub hub) async {
  final store = testStore(hub: hub);
  await store.load();
  final p = await store.addProject(name: 'SR 57/60', number: '230383.1');
  final d = await store.addDay(p, date: DateTime(2026, 12, 22), woNumber: '122226-095', workOrderId: wo122226095);
  await settle();
  return (store, p, d);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('parser',
() {
    test('tonight 122226-095: 4 cylinders, 28, 28, H, H for both requests', () {
      final plans = specimenPlansFromWorkOrder(tonight());
      expect(plans.length, 2);
      expect(plans[0].mixNo, 'RRM23043');
      expect(plans[1].mixNo, 'RRM20034');
      for (final p in plans) {
        expect(p.breaks, four);
        expect(p.total, 4);
        expect(p.size, isNull); // size not named: stays default 4x8
        expect(p.pouringMethod, 'Tailgate');
      }
      expect(specimenPlanFor(plans, '')!.breaks, four); // no mix yet: both agree
      expect(specimenPlanFor(plans, 'RRM20034')!.breaks, four);
    });

    test('schedule phrasings', () {
      expect(parseBreakSchedule('2 at 28 days; 2 hold'), four);
      expect(parseBreakSchedule('2 cylinders 28 days, 2 cylinders hold'), four);
      expect(parseBreakSchedule('1 at 7 days, 2 at 28 days, 1 hold'), ['7', '28', '28', 'H']);
      expect(parseBreakSchedule('1 @ 7d, 2 @ 28d, 1 H'), ['7', '28', '28', 'H']);
      expect(parseBreakSchedule('4 at 28 days'), ['28', '28', '28', '28']);
      expect(parseBreakSchedule('1 at 7 days, 3 at 28 days, 1 hold'), ['7', '28', '28', '28', 'H']);
      expect(parseBreakSchedule('28 days: 2, hold: 2'), four);
      expect(parseBreakSchedule('compaction testing only'), isNull);
      expect(parseBreakSchedule(''), isNull);
    });

    test('remarks used when cylinder_break_schedule is blank', () {
      final plans = specimenPlansFromWorkOrder(woWith([
        {'mix_no': 'RRM20034', 'cylinder_break_schedule': null, 'remarks': '2 cylinders 28 days, 2 cylinders hold. Contact Michael'},
      ]));
      expect(plans.single.breaks, four);
    });

    test('work_instructions fallback when material_test_requests is missing or empty', () {
      final wi = tonight()['work_instructions'] as String;
      for (final details in [null, {}, {'material_test_requests': []}, {'material_test_requests': ['#781']}]) {
        final plans = specimenPlansFromWorkOrder({'id': 'x', 'details': details, 'work_instructions': wi});
        expect(plans.length, 2, reason: '$details');
        expect(plans[0].mixNo, 'RRM23043');
        expect(plans[1].mixNo, 'RRM20034');
        expect(plans[1].breaks, four);
      }
    });

    test('size only when named: 6x12, 4x8, Beams; else null', () {
      expect(parseSpecimenSize('4 - 6x12 cylinders'), '6x12');
      expect(parseSpecimenSize('4 - 6×12 cylinders'), '6x12');
      expect(parseSpecimenSize('4x8 cylinders'), '4x8');
      expect(parseSpecimenSize('3 beams'), 'Beams');
      expect(parseSpecimenSize('2 at 28 days; 2 hold'), isNull);
      final p = specimenPlansFromWorkOrder(woWith([
        {'mix_no': 'A', 'cylinder_break_schedule': '2 at 28 days; 2 hold', 'remarks': '6x12 cylinders'},
      ])).single;
      expect(p.size, '6x12');
      expect(p.breaks, four);
    });

    test('tomorrow 122326-143 Wildlife Crossing: cylinder_size field 6x12 inches, 4 cylinders, 7, 28, 28, H', () {
      final row = woWith([
        {'total_cylinders': 4, 'cylinder_size': '6x12 inches', 'cylinder_break_schedule': '1 at 7 days; 2 at 28 days; 1 hold', 'mix_no': 'S85C440T1'},
      ]);
      final p = specimenPlansFromWorkOrder(row).single;
      expect(p.mixNo, 'S85C440T1');
      expect(p.size, '6x12');
      expect(p.breaks.length, 4);
      expect(p.breaks, ['7', '28', '28', 'H']);
      expect(p.total, 4);
    });

    test('stated total that disagrees with the schedule: no plan', () {
      final plans = specimenPlansFromWorkOrder(woWith([
        {'mix_no': 'A', 'total_cylinders': 5, 'cylinder_break_schedule': '2 at 28 days; 2 hold'},
      ]));
      expect(plans, isEmpty);
    });

    test('multi-request: mix match, agreement, conflict = no guess', () {
      final conflict = specimenPlansFromWorkOrder(woWith([
        {'mix_no': 'RRM23043', 'cylinder_break_schedule': '4 at 28 days'},
        {'mix_no': 'RRM20034', 'cylinder_break_schedule': '2 at 28 days; 2 hold'},
      ]));
      expect(conflict.length, 2);
      expect(specimenPlanFor(conflict, 'RRM23043')!.breaks, ['28', '28', '28', '28']);
      expect(specimenPlanFor(conflict, 'rrm 20034')!.breaks, four);
      expect(specimenPlanFor(conflict, ''), isNull); // no mix, conflict: never guessed
      expect(specimenPlanFor(conflict, 'OTHER'), isNull); // unknown mix, conflict: never guessed
      final one = specimenPlansFromWorkOrder(woWith([
        {'mix_no': 'RRM23043', 'type': 'Soil'},
        {'mix_no': 'RRM20034', 'cylinder_break_schedule': '1 at 7 days, 3 at 28 days, 1 hold'},
      ]));
      expect(specimenPlanFor(one, '')!.breaks, ['7', '28', '28', '28', 'H']); // only one request has cylinder info
    });
  });

  group('store: zero-click from the linked work order', () {
    test('tonight: picking the day from Master fills Sample 1; untouched sample stays blank', () async {
      final hub = SpecHub()..woRows[wo122226095] = tonight();
      final (store, _, d) = await linkedDay(hub);
      final s = await store.addSample(d);
      await settle();
      expect(s.breaks, four);
      expect(s.specimenSize, '4x8');
      expect(s.hasAnyData, isFalse); // never sent blank
      expect(s.carried['specimens:breaks'], '28,28,H,H');
      expect(hub.reads, greaterThan(0));
    });

    test('Sample 2 and a blank New Sample on the same day get the schedule', () async {
      final hub = SpecHub()..woRows[wo122226095] = tonight();
      final (store, _, d) = await linkedDay(hub);
      final s1 = await store.addSample(d);
      s1.truck = '31';
      await store.changed();
      final s2 = await store.addSample(d);
      final s3 = await store.addSample(d, copyLoadInfo: false);
      await settle();
      expect(s2.breaks, four);
      expect(s3.breaks, four);
      expect(s3.hasAnyData, isFalse);
    });

    test('offline: saved plans still apply after reload', () async {
      final hub = SpecHub()..woRows[wo122226095] = tonight();
      final (store, _, d) = await linkedDay(hub);
      await store.addSample(d);
      await settle();
      await store.save();
      hub.online = false;
      final again = testStore(hub: hub);
      await again.load();
      final d2 = again.projects.first.days.first;
      final s2 = await again.addSample(d2);
      expect(s2.breaks, four);
    });

    test('inspector-edited break schedule is never overwritten', () async {
      final hub = SpecHub()..woRows[wo122226095] = tonight();
      final (store, _, d) = await linkedDay(hub);
      final s = await store.addSample(d, copyLoadInfo: false);
      await settle();
      expect(s.breaks, four);
      s.breaks = ['7', '28'];
      await store.changed();
      await store.pullHubMixes();
      expect(s.breaks, ['7', '28']);
      final s2 = await store.addSample(d); // carries the inspector's schedule
      await settle();
      expect(s2.breaks, ['7', '28']);
    });

    test('inspector-edited default kept when edited before the pull; typed count kept', () async {
      final hub = SpecHub()..woRows[wo122226095] = tonight()..online = false;
      final (store, _, d) = await linkedDay(hub);
      final s = await store.addSample(d);
      expect(s.breaks, def);
      s.info['specimens_count'] = '6';
      await store.changed();
      hub.online = true;
      await store.pullHubMixes();
      await settle();
      expect(s.breaks, def);
      expect(s.info['specimens_count'], '6');
    });

    test('edited before the pull to another schedule is kept', () async {
      final hub = SpecHub()..woRows[wo122226095] = tonight()..online = false;
      final (store, _, d) = await linkedDay(hub);
      final s = await store.addSample(d);
      s.breaks = ['28', '28', '28'];
      await store.changed();
      hub.online = true;
      await store.pullHubMixes();
      await settle();
      expect(s.breaks, ['28', '28', '28']);
    });

    test('sent sample is never touched', () async {
      final hub = SpecHub()..woRows[wo122226095] = tonight()..online = false;
      final (store, _, d) = await linkedDay(hub);
      final s = await store.addSample(d);
      s.truck = '12';
      s.sentAt = DateTime.now();
      await store.save();
      hub.online = true;
      await store.pullHubMixes();
      await settle();
      expect(s.breaks, def);
    });

    test('day not linked to a work order: default stays', () async {
      final hub = SpecHub()..woRows[wo122226095] = tonight();
      final store = testStore(hub: hub);
      await store.load();
      final p = await store.addProject(name: 'SR 57/60', number: '230383.1');
      final d = await store.addDay(p, date: DateTime(2026, 12, 22));
      final s = await store.addSample(d);
      await store.pullHubMixes();
      await settle();
      expect(s.breaks, def);
    });

    test('6x12 named on the work order sets the size; user size kept', () async {
      final row = woWith([
        {'mix_no': 'RRM20034', 'cylinder_break_schedule': '2 at 28 days; 2 hold', 'remarks': '6x12 cylinders'},
      ]);
      final hub = SpecHub()..woRows[wo122226095] = row;
      final (store, _, d) = await linkedDay(hub);
      final s = await store.addSample(d);
      await settle();
      expect(s.specimenSize, '6x12');
      expect(s.breaks, four);
      final hub2 = SpecHub()..woRows[wo122226095] = row..online = false;
      SharedPreferences.setMockInitialValues({});
      final (store2, _, d2) = await linkedDay(hub2);
      final u = await store2.addSample(d2);
      u.specimenSize = 'Beams';
      await store2.changed();
      hub2.online = true;
      await store2.pullHubMixes();
      await settle();
      expect(u.specimenSize, 'Beams');
      expect(u.breaks, four);
    });

    test('tomorrow 122326-143: Sample 1 gets 6x12 and 7, 28, 28, H with zero clicks, stays blank', () async {
      const woTomorrow = 'wo-122326-143';
      final hub = SpecHub()
        ..woRows[woTomorrow] = {
          'id': woTomorrow,
          'wo_number': '122326-143',
          'details': {
            'material_test_requests': [
              {'total_cylinders': 4, 'cylinder_size': '6x12 inches', 'cylinder_break_schedule': '1 at 7 days; 2 at 28 days; 1 hold', 'mix_no': 'S85C440T1'},
            ],
          },
        };
      final store = testStore(hub: hub);
      await store.load();
      final pr = await store.addProject(name: 'Route 101 Wildlife Crossing Bridge Phase II', number: '250870.1');
      final d = await store.addDay(pr, date: DateTime(2026, 12, 23), woNumber: '122326-143', workOrderId: woTomorrow);
      await settle();
      final s = await store.addSample(d);
      await settle();
      expect(s.specimenSize, '6x12');
      expect(s.breaks, ['7', '28', '28', 'H']);
      expect(s.hasAnyData, isFalse);
      final s2 = await store.addSample(d);
      await settle();
      expect(s2.specimenSize, '6x12');
      expect(s2.breaks, ['7', '28', '28', 'H']);
    });

    test('conflicting requests: no mix = no guess; ticket/mix pick then decides', () async {
      final row = woWith([
        {'mix_no': 'RRM23043', 'cylinder_break_schedule': '4 at 28 days'},
        {'mix_no': 'RRM20034', 'cylinder_break_schedule': '2 at 28 days; 2 hold'},
      ]);
      final hub = SpecHub()..woRows[wo122226095] = row;
      final (store, _, d) = await linkedDay(hub);
      final s = await store.addSample(d);
      await settle();
      expect(s.breaks, def);
      s.mix['mix_id'] = 'RRM20034';
      await store.changed();
      expect(s.breaks, four);
    });

    test('hub changed later: follows while untouched, not after an edit', () async {
      final hub = SpecHub()..woRows[wo122226095] = tonight();
      final (store, _, d) = await linkedDay(hub);
      final s = await store.addSample(d);
      await settle();
      expect(s.breaks, four);
      hub.woRows[wo122226095] = woWith([
        {'mix_no': 'RRM20034', 'cylinder_break_schedule': '1 at 7 days, 3 at 28 days, 1 hold'},
      ]);
      await store.pullHubMixes();
      await settle();
      expect(s.breaks, ['7', '28', '28', '28', 'H']);
    });
  });
}
