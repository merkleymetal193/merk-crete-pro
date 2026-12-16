// 1.0.0+17 (Patch, Dec 15): the second single-sample send on a day with a
// typed WO that Master doesn't have yet reports as sent (BeeBoop grade of
// +16, row 17). The sample still stays queued as awaitingWo and links later
// to the same rows, as in +16.
// Real gateway, fake hub only. No hub contact.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/remote/remote_service.dart';
import 'package:merk_field/screens/day_screen.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/voice/voice_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'http_fake_hub.dart';

const _wo = {'id': 'wo-31678', 'project_id': 'pr-57', 'wo_number': 'WO1-26-31678', 'work_date': '2026-12-11'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(FieldStore, FieldProject, FieldDay, HttpFakeHub, Directory)> setup({String typed = 'WO1-26-31678'}) async {
    final hub = HttpFakeHub()..workOrders = [];
    final c = hub.newClient();
    await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
    final dir = Directory.systemTemp.createTempSync('crete17');
    final store = FieldStore(hub: SupabaseHubGateway(client: c), documentsDir: dir, remote: RemoteService(), voice: VoiceEngine());
    final p = FieldProject(id: 'p1', name: 'SR 57-60', number: '230383.1');
    store.projects = [p];
    final d = await store.addDay(p, date: DateTime(2026, 12, 11), woNumber: typed);
    return (store, p, d, hub, dir);
  }

  Future<FieldSample> sample(FieldStore s, FieldDay d, String truck) async {
    final x = await s.addSample(d);
    x.truck = truck;
    return x;
  }

  List<String> awaiting(FieldStore s) => [for (final o in s.outbox) if (o.kind == 'sample' && o.lastError == awaitingWoDetail) o.id];
  List<Map<String, dynamic>> rows(HttpFakeHub h, String type) => [for (final t in h.tests) if (t['record_type'] == type) t];
  List<String> keys(HttpFakeHub h) => [for (final t in h.tests) '${t['record_type']}:${t['test_key']}'];

  test('after the day sent (typed WO not in Master), sending another sample again says "Sent to Master."', () async {
    final (s, _, d, hub, _) = await setup();
    final s1 = await sample(s, d, '1963');
    final s3 = await sample(s, d, '2100');
    expect(sendBanner(await s.sendDay(d)), 'Sent 2 samples to Master.');
    expect(awaiting(s), containsAll([s1.id, s3.id]));
    final r = await s.sendSample(s3);
    expect(r.error, isNull);
    expect(r.sent, 1);
    expect(r.queued, 0);
    expect(sendBanner(r), 'Sent to Master.');
    expect(awaiting(s), contains(s3.id), reason: 'still queued to link later');
    expect(s.needsWorkOrder('sample', s3.id), isFalse, reason: 'no badge');
  });

  test('a new sample added later and sent from its page says "Sent to Master.", stays queued, and links later to the same rows', () async {
    final (s, _, d, hub, dir) = await setup();
    final s1 = await sample(s, d, '1963');
    final s3 = await sample(s, d, '2100');
    await s.sendDay(d);
    final s4 = await sample(s, d, '3000');
    final r = await s.sendSample(s4);
    expect(sendBanner(r), 'Sent to Master.');
    expect(r.sent, 1);
    expect(rows(hub, 'concrete_sample'), hasLength(3));
    expect(rows(hub, 'concrete_sample').every((t) => t['work_order_id'] == null), isTrue, reason: 'goes out unlinked');
    expect(awaiting(s), containsAll([s1.id, s3.id, s4.id]), reason: 'all three wait for the WO');
    final before = keys(hub)..sort();

    // Reload from the phone's saved state, then the WO shows up in Master.
    await s.changed();
    final c2 = hub.newClient();
    await c2.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
    final s2 = FieldStore(hub: SupabaseHubGateway(client: c2), documentsDir: dir, remote: RemoteService(), voice: VoiceEngine());
    await s2.load();
    expect(awaiting(s2), hasLength(3), reason: 'the wait survives a restart');
    hub.workOrders = [Map<String, dynamic>.of(_wo)];
    await s2.retryOutbox(now: DateTime.now().add(const Duration(hours: 3)));
    final after = keys(hub)..sort();
    expect(after, before, reason: 'same rows, no duplicates');
    expect(hub.tests.every((t) => t['work_order_id'] == 'wo-31678'), isTrue, reason: 'every row linked');
    expect(s2.outbox, isEmpty);
  });

  test('first single-sample send on a typed-WO-not-in-Master day still says "Sent to Master." (unchanged)', () async {
    final (s, _, d, hub, _) = await setup();
    final s1 = await sample(s, d, '1963');
    final r = await s.sendSample(s1);
    expect(sendBanner(r), 'Sent to Master.');
    expect(awaiting(s), [s1.id]);
    expect(rows(hub, 'concrete_sample'), hasLength(1));
  });

  test('blank-WO day: a later single-sample send still says "Sent to Master." (unchanged)', () async {
    final (s, _, d, hub, _) = await setup(typed: '');
    await sample(s, d, '1963');
    await s.sendDay(d);
    final s4 = await sample(s, d, '3000');
    expect(sendBanner(await s.sendSample(s4)), 'Sent to Master.');
    expect(s.outbox, isEmpty);
  });

  test('held back behind an earlier failure (offline): the sample is still reported as queued, not sent', () async {
    final (s, _, d, hub, _) = await setup();
    await sample(s, d, '1963');
    final s3 = await sample(s, d, '2100');
    await s.sendDay(d);
    s3.truck = '2101'; // edited, needs to go again
    hub.offline = true;
    final r = await s.sendSample(s3);
    expect(r.sent, 0);
    expect(r.queued, 1);
    expect(r.error?.reason, SendFail.offline);
    expect(sendBanner(r), isNot('Sent to Master.'));
  });
}
