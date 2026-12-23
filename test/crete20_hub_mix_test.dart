// 1.0.0+20: Hub public.mix_designs zero-click pull into Saved Mixes, the
// day's linked mix auto-applied to samples, ticket reads combined with the
// saved mix spec, and push-back of mixes saved in Crete Pro. Fake hubs only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/mix_designs.dart';
import 'package:merk_field/hub/ticket_reader.dart';
import 'package:merk_field/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

const proj250870 = '64eebfac-ac1d-45e3-8481-a36e31fdeccb';
const wo250870Dec23 = '3a2c9148-03fa-4e65-af6c-ac7e04a215a7';
const proj230383 = 'f38e87bc-d881-4d16-8782-09e7024eedfe';
const wo230383Dec22 = '86d67229-09ee-4db5-92c5-2b4cf316b1bf';

/// Live Hub row, as PostgREST returns it (Dec 22, 2026).
Map<String, dynamic> s85() => jsonDecode(jsonEncode({
      'id': '72731be1-0864-4283-9dc0-b68cc6fba3c6',
      'project_id': proj250870,
      'work_order_id': wo250870Dec23,
      'work_order_ids': [wo250870Dec23],
      'mix_id': 'S85C440T1',
      'official_name': '1 5000PSI PU PL',
      'nickname': null,
      'supplier': 'National Ready Mix',
      'batch_plant': 'Canoga Park',
      'design_strength_psi': '5000',
      'acceptance_age_days': 42,
      'required_strength_psi': null,
      'slump_target_in': '4.00',
      'slump_tolerance_in': '1.00',
      'slump_min_in': '3.00',
      'slump_max_in': '5.00',
      'air_target_pct': '1.2',
      'air_min_pct': null,
      'air_max_pct': null,
      'unit_weight_pcf': '146.2',
      'wc_ratio': '0.40',
      'cement_factor': '8.51',
      'water_design_gal': '38.0',
      'source_date': 'July 08, 2022',
      'revision': null,
      'approval_ref': 'Submittal No. 42235',
      'materials': [
        {'id': 'cement', 'name': 'CEM1L', 'unit': 'lb', 'design_per_yard_lb': 600},
        {'id': 'fly_ash', 'name': 'Fly Ash F', 'unit': 'lb', 'design_per_yard_lb': 200},
        {'id': 'water', 'name': 'WATERG', 'unit': 'lb', 'design_per_yard_lb': 316.9},
        {'id': null, 'name': 'AGG1', 'unit': 'lb', 'design_per_yard_lb': 1309},
        {'id': null, 'name': 'AGG3/8', 'unit': 'lb', 'design_per_yard_lb': 285},
        {'id': 'sand', 'name': 'SAND', 'unit': 'lb', 'design_per_yard_lb': 1238},
      ],
      'admixtures': [
        {'name': 'EU WR-91', 'unit': 'oz', 'basis': 'per_yard', 'design_per_yard': 24},
      ],
      'source': 'dispatch_bot',
      'source_file_name': 'S85C440T1 - CT 07-307104 - 7-8-222.pdf',
    })) as Map<String, dynamic>;

Map<String, dynamic> rrm(String mixId, String slump) => {
      'id': 'row-$mixId',
      'project_id': proj230383,
      'work_order_id': wo230383Dec22,
      'work_order_ids': [wo230383Dec22],
      'mix_id': mixId,
      'official_name': null,
      'nickname': null,
      'supplier': "Robertson's Ready Mix",
      'batch_plant': mixId == 'RRM20034' ? 'Plant 5 — Pomona' : null,
      'slump_target_in': slump,
      'slump_tolerance_in': null,
      'slump_min_in': null,
      'slump_max_in': null,
      'materials': [],
      'admixtures': [],
      'source': 'dispatch_bot',
    };

class MixHub extends FakeHub implements HubMixDesigns {
  final mixRows = <Map<String, dynamic>>[];
  final woProject = <String, String>{};
  final pushes = <(String, Map<String, dynamic>, List<String>)>[];
  int reads = 0;
  bool fail = false;

  @override
  Future<List<Map<String, dynamic>>> readMixDesigns(List<String> projectIds) async {
    reads++;
    if (!online || fail) throw const SocketException('Failed host lookup: hub');
    return [for (final r in mixRows) if (projectIds.contains(r['project_id'])) jsonDecode(jsonEncode(r)) as Map<String, dynamic>];
  }

  @override
  Future<String?> projectOfWorkOrder(String workOrderId) async {
    if (!online || fail) throw const SocketException('Failed host lookup: hub');
    return woProject[workOrderId];
  }

  @override
  Future<String?> pushMixDesign(String projectId, Map<String, dynamic> row, {List<String> workOrderIds = const []}) async {
    if (!online || fail) throw const SocketException('Failed host lookup: hub');
    pushes.add((projectId, row, workOrderIds));
    return 'pushed-${row['mix_id']}';
  }
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Hub mix_designs row -> SavedMix fields', () {
    test('real S85C440T1 payload', () {
      final f = mixFieldsFromHubRow(s85());
      expect(f['mix_id'], 'S85C440T1');
      expect(f['official_name'], '1 5000PSI PU PL');
      expect(f['supplier'], 'National Ready Mix');
      expect(f['batch_plant'], 'Canoga Park');
      expect(f['design_strength_psi'], '5000');
      expect(f['acceptance_age_days'], '42');
      expect(f['unit_weight_pcf'], '146.2');
      expect(f['slump_min_in'], '3.00');
      expect(f['slump_max_in'], '5.00');
      expect(f['air_target_pct'], '1.2');
      expect(f.containsKey('air_min_pct'), isFalse); // bare air target: no range invented
      expect(f['wc_ratio'], '0.40');
      expect(f['cement_factor'], '8.51');
      expect(f['source_date'], 'July 08, 2022');
      expect(f['approval_ref'], 'Submittal No. 42235');
      expect(f['materials_text'], 'CEM1L 600 lb · Fly Ash F 200 lb · WATERG 316.9 lb · AGG1 1309 lb · AGG3/8 285 lb · SAND 1238 lb · EU WR-91 24 oz');
    });

    test('real RRM23043 payload: bare slump target kept, no range invented', () {
      final f = mixFieldsFromHubRow(rrm('RRM23043', '8.0'));
      expect(f['mix_id'], 'RRM23043');
      expect(f['supplier'], "Robertson's Ready Mix");
      expect(f['slump_target_in'], '8.0');
      expect(f.containsKey('slump_min_in'), isFalse);
      expect(f.containsKey('slump_max_in'), isFalse);
      expect(f.containsKey('materials_text'), isFalse);
    });

    test('target +/- tolerance fills missing min/max; reader key names map', () {
      final f = mixFieldsFromHubRow({'mix_design_number': 'X1', 'official_mix_name': 'Deck', 'producer': 'P', 'cement_factor_sacks': 6.5, 'slump_target_in': 4, 'slump_tolerance_in': 1.5, 'design_strength_psi': 4000.0});
      expect(f['mix_id'], 'X1');
      expect(f['official_name'], 'Deck');
      expect(f['supplier'], 'P');
      expect(f['cement_factor'], '6.5');
      expect(f['slump_min_in'], '2.5');
      expect(f['slump_max_in'], '5.5');
      expect(f['design_strength_psi'], '4000');
    });

    test('merge keeps a typed nickname and edited local values, fills blanks', () {
      final mixes = [SavedMix(id: 'a', nickname: 'My deck mix', fields: {'mix_id': 's85c440t1', 'supplier': 'National (typed)'})];
      final links = <String, HubMixLink>{};
      expect(mergeHubMixRows(mixes, links, [s85()]), isTrue);
      expect(mixes, hasLength(1));
      expect(mixes.first.nickname, 'My deck mix');
      expect(mixes.first.f('supplier'), 'National (typed)');
      expect(mixes.first.f('unit_weight_pcf'), '146.2');
      expect(links['a']!.workOrderIds, [wo250870Dec23]);
      // Second pull, nothing new: no change.
      expect(mergeHubMixRows(mixes, links, [s85()]), isFalse);
      // Hub revises a value the inspector never touched: follows the Hub.
      final rev = s85()..['unit_weight_pcf'] = '147.0';
      mergeHubMixRows(mixes, links, [rev]);
      expect(mixes.first.f('unit_weight_pcf'), '147.0');
      expect(mixes.first.f('supplier'), 'National (typed)');
    });
  });

  group('zero-click store flow', () {
    test('linked WO mix pulled into Saved Mixes and applied to a new sample', () async {
      final h = MixHub()..mixRows.add(s85());
      final store = testStore(hub: h);
      await store.load();
      final p = await store.addProject(name: 'CT 07', number: '250870.1', hubProjectId: proj250870);
      final d = await store.addDay(p, date: DateTime(2026, 12, 23), workOrderId: wo250870Dec23);
      await store.pullHubMixes();
      expect(store.mixes.map((m) => m.mixId), ['S85C440T1']);
      final s = await store.addSample(d);
      expect(s.mixRefId, store.mixes.first.id);
      expect(s.mix['wc_ratio'], '0.40');
      expect(s.mix['slump_min_in'], '3.00');
      expect(s.hasAnyData, isFalse); // auto mix is carried: untouched sample stays blank
      // Saved and reloaded: links survive.
      final s2 = testStore(hub: MixHub()..online = false);
      await s2.load();
      expect(s2.hubMixLinks[store.mixes.first.id]?.workOrderIds, [wo250870Dec23]);
    });

    test('project id learned from the linked work order', () async {
      final h = MixHub()
        ..mixRows.add(s85())
        ..woProject[wo250870Dec23] = proj250870;
      final store = testStore(hub: h);
      await store.load();
      final p = await store.addProject(name: 'CT 07', number: '250870.1');
      await store.addDay(p, date: DateTime(2026, 12, 23), workOrderId: wo250870Dec23);
      await store.pullHubMixes();
      expect(p.hubProjectId, proj250870);
      expect(store.mixes, hasLength(1));
    });

    test('two mixes on one WO (SR 57/60): saved, not auto-applied; ticket Mix ID picks one and keeps ticket values', () async {
      final h = MixHub()..mixRows.addAll([rrm('RRM23043', '8.0'), rrm('RRM20034', '4.0')]);
      final store = testStore(hub: h);
      await store.load();
      final p = await store.addProject(name: 'SR 57/60', number: '230383.1', hubProjectId: proj230383);
      final d = await store.addDay(p, date: DateTime(2026, 12, 22), workOrderId: wo230383Dec22);
      await store.pullHubMixes();
      expect(store.mixes.map((m) => m.mixId).toSet(), {'RRM23043', 'RRM20034'});
      final s = await store.addSample(d);
      expect(s.mixRefId, isNull);
      final n = applyTicketToSample(s, {
        'kind': 'concrete_ticket',
        'fields': {'mix_id': 'rrm20034', 'truck_number': '31', 'load_number': '7', 'ticket_number': '555'},
      }, dayDate: d.date, mixes: store.mixes);
      store.combineSavedMixAfterTicket(s);
      expect(n, greaterThan(0));
      expect(s.truck, '31');
      expect(s.load, '7');
      final m = store.mixById(s.mixRefId)!;
      expect(m.mixId, 'RRM20034');
      expect(s.mix['batch_plant'], 'Plant 5 — Pomona');
      expect(s.mix['slump_target_in'], '4.0');
      expect((s.ticketRead['fields'] as Map)['ticket_number'], '555');
    });

    test('ticket with no Mix ID keeps the auto mix; ticket spec blanks filled from saved mix, ticket values kept', () async {
      final h = MixHub()..mixRows.add(s85());
      final store = testStore(hub: h);
      await store.load();
      final p = await store.addProject(name: 'CT 07', number: '250870.1', hubProjectId: proj250870);
      final d = await store.addDay(p, date: DateTime(2026, 12, 23), workOrderId: wo250870Dec23);
      await store.pullHubMixes();
      final s = await store.addSample(d);
      applyTicketToSample(s, {
        'fields': {'truck_number': '12', 'load_number': '3', 'unit_weight_pcf': '145.0'},
      }, dayDate: d.date, mixes: store.mixes);
      store.combineSavedMixAfterTicket(s);
      expect(store.mixById(s.mixRefId)?.mixId, 'S85C440T1');
      // The ticket reader keeps a ticket's unit weight in ticketRead only;
      // the mix spec unit weight comes from the saved mix.
      expect((s.ticketRead['fields'] as Map)['unit_weight_pcf'], '145.0');
      expect(s.mix['unit_weight_pcf'], '146.2');
      expect(s.mix['cement_factor'], '8.51'); // spec blank filled from saved mix
      expect(s.truck, '12');
      expect(s.load, '3');
    });

    test('a mix already on the sample is never replaced by the day mix', () async {
      final h = MixHub()..mixRows.add(s85());
      final store = testStore(hub: h);
      await store.load();
      final p = await store.addProject(name: 'CT 07', number: '250870.1', hubProjectId: proj250870);
      final d = await store.addDay(p, date: DateTime(2026, 12, 23), workOrderId: wo250870Dec23);
      final s = await store.addSample(d);
      s.mix = {'mix_id': 'OTHER', 'supplier': 'Someone'};
      await store.pullHubMixes();
      expect(s.mix['mix_id'], 'OTHER');
      expect(s.mix['supplier'], 'Someone');
    });

    test('offline / error: nothing changes, nothing throws; plain fake hub never pulled', () async {
      final h = MixHub()
        ..mixRows.add(s85())
        ..online = false;
      final store = testStore(hub: h);
      await store.load();
      final p = await store.addProject(name: 'CT 07', number: '250870.1', hubProjectId: proj250870);
      final d = await store.addDay(p, date: DateTime(2026, 12, 23), workOrderId: wo250870Dec23);
      await store.pullHubMixes();
      expect(store.mixes, isEmpty);
      h.online = true;
      h.fail = true;
      await store.pullHubMixes();
      expect(store.mixes, isEmpty);
      h.fail = false;
      h.loggedIn = false;
      await store.pullHubMixes();
      expect(store.mixes, isEmpty);
      final plain = testStore(hub: FakeHub());
      await plain.load();
      await plain.pullHubMixes();
      final s = await store.addSample(d);
      expect(s.mix, isEmpty);
    });
  });

  group('push back', () {
    test('saved mix goes up to its Hub project with source crete_pro; offline is silent', () async {
      final h = MixHub()..mixRows.add(s85());
      final store = testStore(hub: h);
      await store.load();
      await store.addProject(name: 'CT 07', number: '250870.1', hubProjectId: proj250870);
      await store.pullHubMixes();
      final m = store.mixes.first..nickname = 'Canal';
      await store.pushMixToHub(m);
      expect(h.pushes, hasLength(1));
      expect(h.pushes.first.$1, proj250870);
      expect(h.pushes.first.$2['source'], 'crete_pro');
      expect(h.pushes.first.$2['nickname'], 'Canal');
      expect(h.pushes.first.$2['design_strength_psi'], 5000);
      expect(h.pushes.first.$2['acceptance_age_days'], 42);
      h.online = false;
      await store.pushMixToHub(m);
      expect(h.pushes, hasLength(1));
    });

    test('new typed mix: only linked project, and none when several projects and unused', () async {
      final h = MixHub();
      final store = testStore(hub: h);
      await store.load();
      await store.addProject(name: 'A', number: '1', hubProjectId: proj250870);
      final m = SavedMix(id: 'n1', fields: {'mix_id': 'NEW1', 'wc_ratio': '0.45', 'design_strength_psi': 'about 4000'});
      store.mixes.add(m);
      await store.pushMixToHub(m);
      expect(h.pushes, hasLength(1));
      expect(h.pushes.first.$2.containsKey('design_strength_psi'), isFalse); // non-number never sent
      expect(h.pushes.first.$2['wc_ratio'], 0.45);
      await store.addProject(name: 'B', number: '2', hubProjectId: proj230383);
      final m2 = SavedMix(id: 'n2', fields: {'mix_id': 'NEW2'});
      store.mixes.add(m2);
      await store.pushMixToHub(m2);
      expect(h.pushes, hasLength(1));
    });
  });

}
