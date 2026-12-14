// Build 3 checks: Recently Deleted for samples (Restore / permanent delete
// with hub rows removed through the queue), New Project needs a name or a
// number, Pickup's offline wording.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/doc_read.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/hub/ticket_reader.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/hooks.dart';
import 'package:merk_field/pickup/models.dart' as pkm;
import 'package:merk_field/pickup/store.dart';
import 'package:merk_field/screens/day_screen.dart';
import 'package:merk_field/screens/projects_screen.dart';
import 'package:merk_field/screens/sample_screen.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/theme.dart';
import 'package:merk_field/widgets/common.dart';
import 'package:merk_field/wiring.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

class PartialHub extends FakeHub {
  int upserts = 0;
  bool failSecond = false;
  @override
  Future<void> upsert(HubTarget target, HubRecord record) async {
    upserts++;
    if (failSecond && upserts == 2) throw Exception('check constraint violated');
    return super.upsert(target, record);
  }
}

/// Refuses (4xx) every upsert for one test key.
class PickyHub extends FakeHub {
  String badKey = '';
  @override
  Future<void> upsert(HubTarget target, HubRecord record) async {
    if (record.testKey == badKey) throw StorageExceptionLike('Payload too large', '413');
    return super.upsert(target, record);
  }
}

class StorageExceptionLike implements Exception {
  StorageExceptionLike(this.message, this.code);
  final String message;
  final String code;
  @override
  String toString() => 'StorageException(message: $message, statusCode: $code)';
}


void tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(780, 5000);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget app(Widget home) => MaterialApp(theme: merkTheme(), builder: (c, child) => KeyboardDismissScope(child: child!), home: home);

Future<({FieldStore store, FakeHub hub, FieldDay day})> fresh({FakeHub? hub}) async {
  final h = hub ?? FakeHub();
  final store = testStore(hub: h);
  final p = await store.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
  final d = await store.addDay(p, date: DateTime(2026, 11, 28), woNumber: 'W01-26-31540');
  return (store: store, hub: h, day: d);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('L6 Recently Deleted (samples)', () {
    test('move removes the hub rows (1.0.0+14); restore sends it again to the same rows', () async {
      final f = await fresh();
      final s = await f.store.addSample(f.day);
      s.truck = '31';
      await f.store.sendSample(s);
      await f.store.moveSampleToRecentlyDeleted(f.day, s);
      expect(f.day.samples, isEmpty);
      expect(f.day.deletedSamples.single, same(s));
      expect(s.deletedAt, isNotNull);
      // 1.0.0+14: the hub never shows two rows with one number, so the rows go.
      expect(f.hub.count('concrete_sample'), 0, reason: 'Master row removed');
      expect(f.hub.count('concrete_sample_review'), 0);
      expect(f.hub.deletes, containsAll([s.id, 'review-${s.id}']));
      final inserts = f.hub.inserts;
      // a day send skips it
      await f.store.sendDay(f.day);
      expect(f.hub.inserts, inserts);
      await f.store.restoreSample(f.day, s);
      expect(f.day.samples.single, same(s));
      expect(f.day.deletedSamples, isEmpty);
      expect(s.deletedAt, isNull);
      expect(f.store.outbox.any((o) => o.kind == 'sample' && o.id == s.id), isTrue, reason: 'restore sends it again');
      await f.store.retryOutbox();
      expect(f.hub.count('concrete_sample'), 1);
      expect(f.hub.count('concrete_sample_review'), 1);
      expect(s.isSentAndCurrent, isTrue, reason: 'deletedAt is not content');
    });

    test('Recently Deleted survives a restart; 1.0.0+13: an unsent deleted sample\'s number is open', () async {
      final f = await fresh();
      final s1 = await f.store.addSample(f.day);
      final s2 = await f.store.addSample(f.day);
      s2.truck = '22';
      await f.store.moveSampleToRecentlyDeleted(f.day, s2);
      final store2 = FieldStore(hub: f.hub, documentsDir: f.store.documentsDir);
      await store2.load();
      final d2 = store2.findDay(f.day.id)!.day;
      expect(d2.deletedSamples.single.id, s2.id);
      expect(d2.deletedSamples.single.truck, '22');
      expect(d2.deletedSamples.single.deletedAt, isNotNull);
      expect(d2.samples.single.id, s1.id);
      final s3 = await store2.addSample(d2);
      expect(s3.number, 2);
    });

    test('a queued send is held while deleted and re-queued on restore', () async {
      final f = await fresh();
      final s = await f.store.addSample(f.day);
      s.truck = '31';
      f.hub.online = false;
      await f.store.sendSample(s);
      expect(f.store.outbox.single.kind, 'sample');
      await f.store.moveSampleToRecentlyDeleted(f.day, s);
      expect(f.store.outbox, isEmpty);
      f.hub.online = true;
      await f.store.retryOutbox();
      expect(f.hub.count('concrete_sample'), 0, reason: 'not sent while in Recently Deleted');
      await f.store.restoreSample(f.day, s);
      expect(f.store.outbox.single.kind, 'sample');
      await f.store.retryOutbox();
      expect(f.hub.count('concrete_sample'), 1);
    });

    test('permanent delete from Recently Deleted removes full + Review rows (online)', () async {
      final f = await fresh();
      final s = await f.store.addSample(f.day);
      s.truck = '31';
      await f.store.sendSample(s);
      await f.store.moveSampleToRecentlyDeleted(f.day, s);
      final r = await f.store.deleteSample(f.day, s);
      expect(r.sent, 1);
      expect(f.day.deletedSamples, isEmpty);
      expect(f.hub.count('concrete_sample'), 0);
      expect(f.hub.count('concrete_sample_review'), 0);
    });

    test('permanent delete offline: queued, survives restart, retry twice is fine', () async {
      final f = await fresh();
      final s = await f.store.addSample(f.day);
      s.truck = '31';
      await f.store.sendSample(s);
      await f.store.moveSampleToRecentlyDeleted(f.day, s);
      f.hub.online = false;
      final r = await f.store.deleteSample(f.day, s);
      expect(r.queued, 1);
      expect(permanentDeleteToast(r), 'Deleted. Will remove it from Master when signal returns.');
      final store2 = FieldStore(hub: f.hub, documentsDir: f.store.documentsDir);
      await store2.load();
      expect(store2.outbox.single.kind, 'delete');
      expect(store2.findDay(f.day.id)!.day.deletedSamples, isEmpty);
      f.hub.online = true;
      expect(await store2.retryOutbox(), 1);
      expect(await store2.retryOutbox(), 0);
      expect(f.hub.count('concrete_sample'), 0);
      expect(f.hub.count('concrete_sample_review'), 0);
    });

    test('a queued-but-never-sent sample deleted permanently from Recently Deleted still clears the hub', () async {
      final f = await fresh();
      final s = await f.store.addSample(f.day);
      s.truck = '31';
      f.hub.online = false;
      await f.store.sendSample(s);
      await f.store.moveSampleToRecentlyDeleted(f.day, s);
      f.hub.online = true;
      final r = await f.store.deleteSample(f.day, s);
      expect(r.sent, 1, reason: 'it may have landed before the signal dropped');
      expect(f.store.outbox, isEmpty);
    });

    testWidgets('Delete Sample asks: Recently Deleted or permanent; Restore and Delete forever work', (tester) async {
      tall(tester);
      final f = await fresh();
      final s = await f.store.addSample(f.day);
      s.truck = '31';
      await tester.runAsync(() => f.store.sendSample(s));
      await tester.pumpWidget(app(DayScreen(store: f.store, day: f.day)));
      await tester.tap(find.byKey(const ValueKey('day-sample-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tile-delete')));
      await tester.pumpAndSettle();
      expect(find.text('Move to Recently Deleted'), findsOneWidget);
      expect(find.text('Delete permanently'), findsOneWidget);
      expect(find.textContaining('stays in Master'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('del-recent')));
      await tester.pumpAndSettle();
      expect(f.day.deletedSamples.length, 1);
      expect(find.byKey(const ValueKey('day-sample-1')), findsNothing);
      expect(find.text('Recently Deleted (1)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('day-recently-deleted')));
      await tester.pumpAndSettle();
      expect(find.text('Sample 1'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('restore-1')));
      await tester.pumpAndSettle();
      expect(f.day.samples.single, same(s));
      expect(find.text('Nothing in Recently Deleted.'), findsOneWidget);
      // delete forever from Recently Deleted
      await tester.runAsync(() => f.store.moveSampleToRecentlyDeleted(f.day, s));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('forever-1')));
      await tester.pumpAndSettle();
      expect(find.text('It is also removed from Master and Review. This cannot be undone.'), findsOneWidget);
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(f.day.deletedSamples, isEmpty);
      expect(f.hub.count('concrete_sample'), 0);
    });

    testWidgets('Delete permanently straight from the sample page', (tester) async {
      tall(tester);
      final f = await fresh();
      final s = await f.store.addSample(f.day);
      await tester.pumpWidget(app(SampleScreen(store: f.store, day: f.day, sample: s)));
      await tester.tap(find.byKey(const ValueKey('tile-delete')));
      await tester.pumpAndSettle();
      expect(find.textContaining('stays in Master'), findsNothing, reason: 'never sent');
      await tester.tap(find.byKey(const ValueKey('del-permanent')));
      await tester.pumpAndSettle();
      expect(f.day.samples, isEmpty);
      expect(f.day.deletedSamples, isEmpty);
    });
  });

  group('L10 New Project needs a name or a project number', () {
    Future<void> open(WidgetTester tester, FieldStore store) async {
      await tester.pumpWidget(app(ProjectsScreen(store: store)));
      await tester.tap(find.byKey(const ValueKey('projects-new')));
      await tester.pumpAndSettle();
    }

    testWidgets('blank is refused', (tester) async {
      tall(tester);
      final store = testStore();
      await open(tester, store);
      await tester.tap(find.byKey(const ValueKey('proj-save')));
      await tester.pumpAndSettle();
      expect(find.text('Type a project name or project number.'), findsOneWidget);
      expect(store.projects, isEmpty);
    });

    testWidgets('number only is saved and shown by its number', (tester) async {
      tall(tester);
      final store = testStore();
      await open(tester, store);
      await tester.enterText(find.byKey(const ValueKey('proj-number')), '260412.1');
      await tester.tap(find.byKey(const ValueKey('proj-save')));
      await tester.pumpAndSettle();
      expect(store.projects.single.number, '260412.1');
      expect(store.projects.single.displayName, '260412.1');
      expect(find.text('260412.1'), findsWidgets);
    });

    testWidgets('name only is saved', (tester) async {
      tall(tester);
      final store = testStore();
      await open(tester, store);
      await tester.enterText(find.byKey(const ValueKey('proj-name')), 'Harbor Blvd Bridge');
      await tester.tap(find.byKey(const ValueKey('proj-save')));
      await tester.pumpAndSettle();
      expect(store.projects.single.name, 'Harbor Blvd Bridge');
    });
  });

  test('Pickup offline message is "Saved, will send when signal returns."', () async {
    final hub = FakeHub()..online = false;
    final store = testStore(hub: hub);
    final docs = Directory.systemTemp.createTempSync('pk3');
    PickupStore.debugDocumentsDir = docs;
    final pickups = PickupStore();
    wirePickups(store, pickups, docs: docs);
    final proj = pkm.Project(id: 'pp', name: 'Harbor Blvd Bridge', number: '260412.1');
    final pick = pkm.Pickup(id: 'pk1', projectId: 'pp', title: 'Pickup 1', jobSite: 'Harbor Blvd Bridge', workOrder: 'W01-26-31540', date: DateTime(2026, 11, 28));
    hub.failNextWith = null;
    final msg = await pickupHooks.onSend!(pick, proj, emailed: true);
    expect(msg, 'Saved, will send when signal returns.');
    expect(const SendError(SendFail.offline).message, 'Saved, will send when signal returns.');
  });

  group('Baily build 2 re-audit', () {
    test('H1 a ticket for a different mix replaces the carried mix (saved mix linked) with a note', () async {
      final f = await fresh();
      f.store.mixes = [
        SavedMix(id: 'm1', nickname: 'Footing', fields: {'mix_id': 'AAA', 'official_name': 'Mix A'}),
        SavedMix(id: 'm2', nickname: 'Wall', fields: {'mix_id': 'BBB', 'official_name': 'Mix B'}),
      ];
      final s1 = await f.store.addSample(f.day);
      applyTicketToSample(s1, {'kind': 'concrete_ticket', 'fields': {'mix_id': 'AAA', 'ticket_number': '1'}}, dayDate: f.day.date, mixes: f.store.mixes);
      expect(s1.mix['mix_id'], 'AAA');
      expect(ticketMixReplacedNote(s1), isNull);
      final s2 = await f.store.addSample(f.day);
      expect(s2.mix['mix_id'], 'AAA', reason: 'copied from sample 1');
      applyTicketToSample(s2, {'kind': 'concrete_ticket', 'fields': {'mix_id': 'bbb', 'ticket_number': '2'}}, dayDate: f.day.date, mixes: f.store.mixes);
      expect(s2.mix['mix_id'], 'BBB');
      expect(s2.mixRefId, 'm2');
      expect(s2.mixNickname, 'Wall');
      expect(ticketMixReplacedNote(s2), 'Ticket mix bbb replaced mix AAA.');
      expect(effectiveInfo(s2, 'mix', day: f.day), 'BBB · Mix B');
      // same mix again: nothing replaced
      final s3 = await f.store.addSample(f.day);
      applyTicketToSample(s3, {'kind': 'concrete_ticket', 'fields': {'mix_id': 'BBB'}}, dayDate: f.day.date, mixes: f.store.mixes);
      expect(ticketMixReplacedNote(s3), isNull);
      expect(s3.mixRefId, 'm2');
    });

    test('H1 no saved mix for the ticket: the old mix is cleared and the ticket mix is used', () async {
      final f = await fresh();
      final s1 = await f.store.addSample(f.day);
      s1.mix = {'mix_id': 'AAA', 'official_name': 'Mix A', 'design_strength_psi': '4000'};
      s1.mixMaterials = [{'name': 'x'}];
      final s2 = await f.store.addSample(f.day);
      applyTicketToSample(s2, {'kind': 'concrete_ticket', 'fields': {'mix_id': 'CCC', 'official_mix_name': 'Mix C'}}, dayDate: f.day.date);
      expect(s2.mix['mix_id'], 'CCC');
      expect(s2.mix['official_name'], 'Mix C');
      expect(s2.mix.containsKey('design_strength_psi'), isFalse);
      expect(s2.mixMaterials, isEmpty);
      expect(s2.photos.where((p) => p.kind == 'mix_design'), isEmpty);
      final review = s2.mix['mix_id'];
      expect(review, 'CCC');
    });

    test('M1 a half-sent sample (full row landed, Review refused) is still removed from the hub on delete', () async {
      final hub = PartialHub()..failSecond = true;
      final f = await fresh(hub: hub);
      final s = await f.store.addSample(f.day);
      s.truck = '5';
      final r = await f.store.sendSample(s);
      expect(r.error?.reason, SendFail.refused);
      expect(s.sentAt, isNull);
      expect(hub.count('concrete_sample'), 1);
      expect(s.hubTouched, isTrue);
      final d = await f.store.deleteSample(f.day, s);
      expect(d.sent, 1);
      expect(hub.count('concrete_sample'), 0);
      expect(hub.deletes, containsAll([s.id, 'review-${s.id}']));
      expect(f.store.outbox, isEmpty);
    });

    test('M1 a never-touched sample still needs no hub call', () async {
      final f = await fresh();
      final s = await f.store.addSample(f.day);
      f.hub.online = false;
      s.truck = '5';
      await f.store.sendSample(s); // offline before anything reached the hub
      expect(s.hubTouched, isFalse);
    });

    test('M2 batch weight keeps fly ash Type F/C and uses only the real water line', () {
      Map<String, dynamic> tk(List<Map<String, dynamic>> m, [Map<String, dynamic>? f]) => {'fields': f ?? {}, 'materials': m};
      final base = [
        {'id': 'cement', 'name': 'Cement Type II/V', 'actual_lb': 4000, 'unit': 'lb'},
        {'id': 'fly_ash', 'name': 'Fly Ash Type F', 'actual_lb': 1000, 'unit': 'lb'},
        {'id': null, 'name': 'Type C', 'actual_lb': 500, 'unit': 'lb'},
        {'id': 'sand', 'name': 'Sand', 'actual_lb': 12000, 'unit': 'lb'},
        {'id': 'agg3', 'name': '3/4 Rock', 'actual_lb': 15000, 'unit': 'lb'},
        {'id': 'water', 'name': 'Water', 'actual_lb': 218, 'unit': 'gal'},
      ];
      expect(ticketBatchWeightLb(tk(base)), closeTo(32500 + 218 * 8.33, 0.01));
      // a "Water Reducer" line never replaces the water, with or without a unit
      for (final u in ['oz', null]) {
        final m = [...base, {'id': null, 'name': 'Water Reducer', 'actual_lb': 216, 'unit': u}];
        expect(ticketBatchWeightLb(tk(m)), closeTo(32500 + 218 * 8.33, 0.01), reason: 'unit $u');
      }
      // C-494 / TYPEA in floz are left out
      final ad = [...base, {'id': null, 'name': 'ASTM C-494 TYPE A', 'actual_lb': 450, 'unit': 'oz'}, {'id': null, 'name': 'TYPEA', 'actual_lb': 216, 'unit': 'floz'}];
      expect(ticketBatchWeightLb(tk(ad)), closeTo(32500 + 218 * 8.33, 0.01));
      // water with no unit is never guessed
      final noUnit = [
        {'id': 'cement', 'name': 'Cement', 'actual_lb': 5000},
        {'id': 'sand', 'name': 'Sand', 'actual_lb': 30000},
        {'id': 'water', 'name': 'Water', 'actual_lb': 1000},
      ];
      expect(ticketBatchWeightLb(tk(noUnit)), isNull);
      expect(ticketBatchWeightLb(tk(noUnit, {'water_batched_gal': 120})), closeTo(35000 + 120 * 8.33, 0.01));
      expect(ticketBatchWeightLb({'fields': {'total_batch_weight_lb': '35,004'}, 'materials': []}), 35004);
    });

    test('M2 the two real tickets still add up the same', () {
      Map<String, dynamic> fx(String n) => jsonDecode(File('test/fixtures/real/$n.json').readAsStringSync()) as Map<String, dynamic>;
      expect(ticketBatchWeightLb(fx('national_273983_a')), closeTo(35004.27, 0.01));
      expect(ticketBatchWeightLb(fx('national_273983_b')), closeTo(35004.27, 0.01));
      expect(ticketBatchWeightLb(fx('catalina_2168286')), closeTo(41495.94, 0.01));
    });

    test('M4 only network / 5xx / timeouts are offline; 4xx is a per-item refusal', () {
      for (final t in [
        'PostgrestException(message: duplicate key, code: 23505, details: work_order 502 row, hint: null)',
        'Exception: remaining connection slots are reserved',
        'ClientException: 413 payload too large',
        'StorageException(message: Payload too large, statusCode: 413)',
        'ClientException: status 404',
      ]) {
        expect(classifyError(Exception(t)).reason, SendFail.refused, reason: t);
      }
      for (final t in ['SocketException: Failed host lookup', 'HTTP 503 Service Unavailable', 'status code: 504', 'Connection reset by peer', 'TimeoutException after 0:00:30']) {
        expect(classifyError(Exception(t)).reason, SendFail.offline, reason: t);
      }
    });

    test('M4 one refused item never blocks the queue; it is badged, kept and retried with backoff', () async {
      final hub = PickyHub();
      final f = await fresh(hub: hub);
      final bad = await f.store.addSample(f.day);
      bad.truck = '1';
      final good = await f.store.addSample(f.day);
      good.truck = '2';
      hub.online = false;
      await f.store.sendDay(f.day);
      expect(f.store.outbox.length, 2);
      hub.online = true;
      hub.badKey = bad.id;
      final t0 = DateTime.now();
      final done = await f.store.retryOutbox(now: t0);
      expect(done, 1);
      expect(good.sentAt, isNotNull, reason: 'the item behind the bad one still went');
      expect(f.store.needsAttention('sample', bad.id), isTrue);
      expect(f.store.outbox.single.attempts, 1);
      // not retried again right away
      expect(await f.store.retryOutbox(now: t0.add(const Duration(seconds: 20))), 0);
      expect(f.store.outbox.single.attempts, 1);
      // after the wait it is tried again; fixed now, so it goes
      hub.badKey = '';
      expect(await f.store.retryOutbox(now: t0.add(const Duration(minutes: 2))), 1);
      expect(f.store.outbox, isEmpty);
      expect(bad.sentAt, isNotNull);
    });

    test('M4 a refused sample send is kept for retry (not dropped)', () async {
      final hub = PickyHub();
      final f = await fresh(hub: hub);
      final s = await f.store.addSample(f.day);
      s.truck = '1';
      hub.badKey = s.id;
      final r = await f.store.sendSample(s);
      expect(r.error?.reason, SendFail.refused);
      expect(f.store.needsAttention('sample', s.id), isTrue);
      // survives restart with its attempt count
      final store2 = FieldStore(hub: hub, documentsDir: f.store.documentsDir);
      await store2.load();
      expect(store2.outbox.single.attempts, 1);
    });

    test('L4 permanent delete also removes the sample pictures from the hub', () async {
      final f = await fresh();
      final s = await f.store.addSample(f.day);
      s.truck = '1';
      final rel = await f.store.savePhoto(Uint8List.fromList(List.filled(10, 1)), 'cyl.jpg');
      s.photos.add(FieldPhoto(id: 'p1', kind: 'cylinders', path: rel));
      await f.store.sendSample(s);
      expect(f.hub.files.any((x) => x.contains('-${s.id}-')), isTrue);
      await f.store.deleteSample(f.day, s);
      expect(f.hub.fileDeletes, [s.id]);
      expect(f.hub.files.any((x) => x.contains('-${s.id}-')), isFalse);
    });

    test('L5 a pickup deleted permanently removes its hub row (queued offline); Recently Deleted keeps it', () async {
      final hub = FakeHub();
      final store = testStore(hub: hub);
      final docs = Directory.systemTemp.createTempSync('pk5');
      PickupStore.debugDocumentsDir = docs;
      final pickups = PickupStore();
      wirePickups(store, pickups, docs: docs);
      final proj = await pickups.addProject(name: 'Harbor Blvd Bridge', number: '260412.1');
      final pick = await pickups.addPickup(proj);
      await store.sendPickup(pick, proj, emailed: true);
      expect(hub.count('pickup_request'), 1);
      await pickups.deletePickup(pick);
      expect(hub.count('pickup_request'), 1, reason: 'Recently Deleted keeps the hub row');
      hub.online = false;
      await pickups.permanentlyDeletePickup(pick);
      expect(store.outbox.single.kind, 'pickupdelete');
      hub.online = true;
      await store.retryOutbox();
      expect(hub.count('pickup_request'), 0);
      expect(store.outbox, isEmpty);
      // whole project deleted permanently: its pickups' rows go too
      final p2 = await pickups.addPickup(proj);
      await store.sendPickup(p2, proj, emailed: true);
      await pickups.permanentlyDeleteProject(proj);
      expect(hub.count('pickup_request'), 0);
    });

    test('L7 yield uses the unit weight as shown and accepts a typed comma', () async {
      final f = await fresh();
      final s = await f.store.addSample(f.day);
      s.tare = '8.05';
      s.vom = '0.2500';
      s.gross = '44.27'; // 144.88 -> shown 144.9
      s.ticketRead = {'fields': {'cubic_yards': 9}, 'materials': []};
      s.info['batch_weight_lb'] = '35,004';
      expect(s.unitWeightText, '144.9');
      expect(effectiveInfo(s, 'yield_yd3', day: f.day), (35004 / 144.9 / 27).toStringAsFixed(2));
      expect(effectiveInfo(s, 'relative_yield', day: f.day), isNotEmpty);
    });

    test('L9 supplier and plant come from this load\'s ticket first, then the mix', () async {
      final f = await fresh();
      final s = await f.store.addSample(f.day);
      s.mix = {'supplier': 'Mix Co', 'batch_plant': 'Plant 12'};
      expect(effectiveInfo(s, 'plant', day: f.day), 'Plant 12');
      s.ticketRead = {'fields': {'producer': 'Ticket Co', 'batch_plant': 'Alameda Plant', 'supplier': 'null'}, 'materials': []};
      expect(effectiveInfo(s, 'plant', day: f.day), 'Alameda Plant');
      expect(effectiveInfo(s, 'supplier', day: f.day), 'Ticket Co', reason: '"null" text is empty');
    });

    test('L10 multi-page reads join material lists; mix design extras are kept', () {
      final merged = mergeReads([
        {'kind': 'concrete_ticket', 'fields': {'ticket_number': '1', 'plant': 'null'}, 'materials': [{'name': 'Sand', 'actual_lb': 1}], 'reader_version': 'v10'},
        {'kind': 'concrete_ticket', 'fields': {'plant': '142'}, 'materials': [{'name': 'Sand', 'actual_lb': 1}, {'name': 'Rock', 'actual_lb': 2}]},
      ]);
      expect((merged['materials'] as List).length, 2);
      expect(merged['fields']['plant'], '142');
      expect(merged['reader_version'], 'v10');
      final md = jsonDecode(File('test/fixtures/concrete_mix_design.json').readAsStringSync()) as Map<String, dynamic>;
      final fields = mixFieldsFromRead(md);
      for (final k in ['slump_target_in', 'cementitious_lb_per_yd3', 'max_aggregate_size', 'cement_type']) {
        if ((md['fields'] as Map)[k] != null) expect(fields.containsKey(k), isTrue, reason: k);
      }
    });
  });
}
