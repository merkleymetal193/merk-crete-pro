// 1.0.0+18 r7 (Patch, Dec 17; PAT-14 tests-only pass, GR-11 plan pre-approved
// by BeeBoop Dec 16 11:46 PM PT): locks the R6-1 guards that Baily's audit
// (BAILY_AUDIT_18r6.md MUST-1) found untested. Each test goes red when its
// guard mutation is applied to lib/store.dart:
//   S3 sample prune scope (store.dart:1140)        P2 split-pickup part scope (:1776-1779)
//   S4 sample stopped send (:1128)                 P5 refused map still drawn stays held (:1757)
//   P4 pickup stopped send (:1781)                 P10 held map whose location is gone is dropped (:1779)
// Adapted from Baily's probes BAILY P1-P5, plus the split-pickup test.
// Tests only: lib/, pubspec.yaml and every existing test are byte-identical to r6.
// Real gateway over the fake HTTP hub (no hub contact).
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' show BaseClient, BaseRequest, ClientException, StreamedResponse;


import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/pickup/hooks.dart';
import 'package:merk_field/pickup/models.dart' as pm;
import 'package:merk_field/remote/remote_service.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/voice/voice_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'http_fake_hub.dart';

const _wo = {'id': 'wo-31678', 'project_id': 'pr-57', 'wo_number': 'WO1-26-31678', 'work_date': '2026-12-11'};
const _a = {'id': 'wo-a', 'project_id': 'pr-a', 'wo_number': 'WO3-26-03715'};
const _b = {'id': 'wo-b', 'project_id': 'pr-b', 'wo_number': 'WO3-26-03716'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => pickupHooks.store = null);

  // r7: [storageOffline], when set, makes only the Storage file calls fail like
  // no signal (the hub lookups before them still answer), so a send stops
  // inside the picture loop. hub.offline fails every call, lookups included.
  Future<(FieldStore, HttpFakeHub)> gw(List<Map<String, dynamic>>? wos, [List<bool>? storageOffline]) async {
    final hub = HttpFakeHub()..workOrders = wos == null ? null : [for (final w in wos) Map<String, dynamic>.of(w)];
    final c = storageOffline == null
        ? hub.newClient()
        : SupabaseClient(HttpFakeHub.url, HttpFakeHub.key, httpClient: _StorageOfflineClient(hub, storageOffline), authOptions: const AuthClientOptions(autoRefreshToken: false));
    await c.auth.recoverSession(jsonEncode(HttpFakeHub.sessionJson()));
    final store = FieldStore(hub: SupabaseHubGateway(client: c), documentsDir: Directory.systemTemp.createTempSync('crete18r7'), remote: RemoteService(), voice: VoiceEngine());
    return (store, hub);
  }

  String classifyOf(Object e) => classifyError(e).reason.name;

  final proj = pm.Project(id: 'pp1', name: 'Grand Ave night pour');

  /// Runs [body] with debugPrint captured; returns the "not filed" log lines.
  Future<int> notFiledLogs(Future<void> Function() body) async {
    final logs = <String>[];
    final old = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) {
      if (m != null) logs.add(m);
    };
    try {
      await body();
    } finally {
      debugPrint = old;
    }
    return logs.where((x) => x.startsWith('Crete Pro file not filed')).length;
  }

  DateTime later(int min) => DateTime.now().add(Duration(minutes: min));

  // Stops the next file upload: signed out (expired Storage login) or offline.
  void stop(HttpFakeHub hub, String how, List<bool> storageOffline) {
    if (how == 'signIn') {
      hub.storageJwt = 'jwt expired';
    } else {
      storageOffline[0] = true;
    }
  }

  void unstop(HttpFakeHub hub, List<bool> storageOffline) {
    hub.storageJwt = null;
    storageOffline[0] = false;
  }

  group('r7 S3/S4: sample prune scope and stopped send', () {
    /// Sample with picture a (truck ticket, sends fine) and picture b
    /// (zzcyl, refused and held).
    Future<(FieldStore, HttpFakeHub, FieldSample, File)> heldSecond(List<bool> so) async {
      final (s, hub) = await gw([_wo], so);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final x = await s.addSample(d);
      x.truck = '1963';
      final f1 = File('${s.documentsDir!.path}/a.jpg')..writeAsBytesSync([1, 2, 3]);
      File('${s.documentsDir!.path}/b.jpg').writeAsBytesSync([4, 5, 6]);
      x.photos.add(FieldPhoto(id: 'ph1', kind: 'truck_ticket', path: 'a.jpg', name: 'a.jpg'));
      x.photos.add(FieldPhoto(id: 'ph2', kind: 'zzcyl', path: 'b.jpg', name: 'b.jpg'));
      hub.refuseUpload.add('zzcyl');
      final n = await notFiledLogs(() => s.sendSample(x));
      expect(n, 1);
      expect(s.refusedFiles.where((k) => k.startsWith('sample|${x.id}|ph2|')), hasLength(1));
      // Picture a changes, so the next send uploads it again (and can stop there).
      f1.writeAsBytesSync([9, 9, 9, 9]);
      return (s, hub, x, f1);
    }

    for (final how in ['signIn', 'offline']) {
      test('r7 S4: sample send stopped ($how) on the first picture keeps the later held picture held and logged once', () async {
        final so = [false];
        final (s, hub, x, _) = await heldSecond(so);
        stop(hub, how, so);
        Object? err;
        try {
          await notFiledLogs(() => s.sendSample(x));
        } catch (e) {
          err = e;
        }
        expect(err == null ? s.outbox.where((o) => o.id == x.id).map((o) => o.lastError).toList() : [classifyOf(err)], [how == 'signIn' ? SendFail.signIn.name : SendFail.offline.name], reason: 'the send stopped on $how');
        expect(s.refusedFiles.where((k) => k.startsWith('sample|${x.id}|ph2|')), hasLength(1), reason: 'a stopped send must not drop a held picture the loop never reached');
        unstop(hub, so);
        final n = await notFiledLogs(() => s.sendSample(x));
        expect(s.refusedFiles.where((k) => k.startsWith('sample|${x.id}|ph2|')), hasLength(1), reason: 'still held (still refused)');
        expect(n, 0, reason: 'logged once');
      });
    }

    test('r7 S3: sending sample B never drops sample A held picture; A is logged once', () async {
      final (s, hub) = await gw([_wo]);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final a = await s.addSample(d);
      a.truck = '1';
      final b = await s.addSample(d);
      b.truck = '2';
      File('${s.documentsDir!.path}/a.jpg').writeAsBytesSync([1, 2, 3]);
      a.photos.add(FieldPhoto(id: 'pa', kind: 'truck_ticket', path: 'a.jpg', name: 'a.jpg'));
      hub.refuseUpload.add('${a.id}-truck_ticket');
      var logs = await notFiledLogs(() => s.sendSample(a));
      expect(s.refusedFiles, hasLength(1));
      final keyA = s.refusedFiles.single;
      expect(keyA, startsWith('sample|${a.id}|pa|'));
      logs += await notFiledLogs(() => s.sendSample(b));
      expect(s.refusedFiles, [keyA], reason: "sample B's prune leaves sample A's held picture alone");
      logs += await notFiledLogs(() => s.retryOutbox(now: later(10)));
      logs += await notFiledLogs(() => s.sendSample(a));
      expect(s.refusedFiles, [keyA], reason: 'A still held (still refused)');
      expect(logs, 1, reason: 'A logged once');
    });
  });

  group('r7 P4/P5/P10/P2: pickup prune guards', () {
    /// Pickup with a photo and a route picture; the route is refused and held.
    Future<(FieldStore, HttpFakeHub, pm.Pickup)> heldRoute(List<bool> so) async {
      final (s, hub) = await gw([_wo], so);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      pickupHooks.routeImage = (_) async => Uint8List.fromList([7, 7]);
      addTearDown(() => pickupHooks.routeImage = null);
      final pk = pm.Pickup(id: 'pkstop', projectId: 'pp1', title: 'T', workOrder: 'WO1-26-31678', dayId: d.id, photos: [pm.PickupPhoto(id: 'q1', bytes: [1, 2])]);
      hub.refuseUpload.add('-route.png');
      final n = await notFiledLogs(() => s.sendPickup(pk, proj));
      expect(n, 1);
      expect(s.refusedFiles, hasLength(1));
      expect(s.refusedFiles.single, startsWith('pickup|crete-pro-pickup-pkstop-route.png|'));
      return (s, hub, pk);
    }

    for (final how in ['signIn', 'offline']) {
      test('r7 P4: pickup send stopped ($how) on the photo keeps the later held route picture held and logged once', () async {
        final so = [false];
        final (s, hub, pk) = await heldRoute(so);
        final key = s.refusedFiles.single;
        stop(hub, how, so);
        final res = await s.sendPickup(pk, proj);
        expect(res.error?.reason.name, how == 'signIn' ? SendFail.signIn.name : SendFail.offline.name, reason: 'the send stopped on $how');
        expect(s.refusedFiles, [key], reason: 'a stopped pickup send must not drop a held file the loop never reached');
        unstop(hub, so);
        final n = await notFiledLogs(() => s.sendPickup(pk, proj));
        expect(s.refusedFiles, [key], reason: 'still held (still refused)');
        expect(n, 0, reason: 'logged once');
      });
    }

    Future<(FieldStore, HttpFakeHub, pm.Pickup)> mapPickup(String id) async {
      final (s, hub) = await gw([_wo]);
      final p = await s.addProject(name: 'SR 57-60', number: '230383.1');
      final d = await s.addDay(p, date: DateTime(2026, 12, 11), woNumber: 'WO1-26-31678');
      final pk = pm.Pickup(id: id, projectId: 'pp1', title: 'T', workOrder: 'WO1-26-31678', dayId: d.id, lat: 34.1, lon: -117.8);
      return (s, hub, pk);
    }

    test('r7 P5: a refused pickup map that is still drawn stays held, is logged once, and the pickup stays pending', () async {
      final (s, hub, pk) = await mapPickup('pkmap');
      hub.refuseUpload.add('-map.png');
      final n1 = await notFiledLogs(() => s.sendPickup(pk, proj));
      expect(n1, 1);
      expect(s.refusedFiles, hasLength(1));
      expect(s.refusedFiles.single, startsWith('pickup|crete-pro-pickup-pkmap-map.png|'));
      expect(s.outbox.where((o) => o.id == pk.id).map((o) => o.lastError), [FieldStore.heldFileDetail]);
      final n2 = await notFiledLogs(() => s.sendPickup(pk, proj));
      expect(s.refusedFiles, hasLength(1), reason: 'still drawn: still held after a 2nd send');
      expect(n2, 0, reason: 'no 2nd log');
      expect(s.outbox.where((o) => o.id == pk.id).map((o) => o.lastError), [FieldStore.heldFileDetail], reason: 'pickup stays pending');
      // The refusal is lifted: the held map is written again and the pickup leaves the queue.
      hub.refuseUpload.clear();
      await notFiledLogs(() => s.sendPickup(pk, proj));
      expect(s.refusedFiles, isEmpty);
      expect(hub.uploads.keys.where((k) => k.endsWith('crete-pro-pickup-pkmap-map.png')), hasLength(1), reason: 'retried and filed');
      expect(s.outbox.where((o) => o.id == pk.id), isEmpty);
    });

    test('r7 P10: a held map whose location was removed is dropped; the pickup leaves the queue and is not re-sent', () async {
      final (s, hub, pk) = await mapPickup('pkmap2');
      hub.refuseUpload.add('-map.png');
      await notFiledLogs(() => s.sendPickup(pk, proj));
      expect(s.refusedFiles, hasLength(1));
      pk.lat = null;
      pk.lon = null;
      await notFiledLogs(() => s.sendPickup(pk, proj));
      expect(s.refusedFiles, isEmpty, reason: 'map no longer drawn: held entry dropped');
      expect(s.outbox.where((o) => o.id == pk.id), isEmpty, reason: 'pickup leaves the queue');
      for (final m in [10, 20, 30]) {
        await notFiledLogs(() => s.retryOutbox(now: later(m)));
      }
      expect(s.outbox.where((o) => o.id == pk.id), isEmpty);
      expect(s.refusedFiles, isEmpty);
    });

    test('r7 P2: split pickup: sending part B never drops part A held photo; A is logged once', () async {
      // Day with no typed WO and no Master link, samples on two WOs: the
      // pickup is split, one part per WO, each with its own copy of the photo.
      final (s, hub) = await gw([_a, _b]);
      final p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: '26-0412');
      s.projects = [p];
      final d = await s.addDay(p, date: DateTime(2026, 12, 10));
      final samples = <pm.Sample>[];
      final wos = ['WO3-26-03715', 'WO3-26-03716'];
      for (var i = 0; i < wos.length; i++) {
        final t = await s.addSample(d);
        t.woNumber = wos[i];
        samples.add(pm.Sample(id: 's$i', testId: t.id, sets: 1, perSet: 1, mixId: 'M$i'));
      }
      final pk = pm.Pickup(id: 'pk1', projectId: 'pp1', title: 'T', dayId: d.id, samples: samples, photos: [pm.PickupPhoto(id: 'ph1', bytes: [1, 2, 3], name: 'a.jpg')]);
      s.pickupJobs['pk1'] = (pk, proj);
      // Part A (WO3-26-03715) is sent first; its photo copy is refused and held.
      hub.refuseUpload.add('-WO3-26-03715-photo-1');
      var logs = await notFiledLogs(() => s.sendPickup(pk, proj));
      expect(logs, 1);
      expect(s.refusedFiles, hasLength(1));
      final keyA = s.refusedFiles.single;
      expect(keyA, startsWith('pickup|crete-pro-pickup-pk1-WO3-26-03715-photo-1.jpg|'));
      // Send again: part A retries (still refused, stays held), then part B's
      // prune runs and must leave part A's held file alone.
      logs += await notFiledLogs(() => s.sendPickup(pk, proj));
      expect(s.refusedFiles, [keyA], reason: "part B's prune leaves part A's held photo alone");
      logs += await notFiledLogs(() async {
        s.pickupJobs['pk1'] = (pk, proj);
        await s.retryOutbox(now: later(10));
      });
      expect(s.refusedFiles, [keyA]);
      expect(logs, 1, reason: 'part A logged once');
    });
  });
}

/// r7: the fake hub's own client, except that Storage file calls throw like no
/// signal while [storageOffline] is set.
class _StorageOfflineClient extends BaseClient {
  _StorageOfflineClient(this.hub, this.storageOffline);
  final HttpFakeHub hub;
  final List<bool> storageOffline;
  @override
  Future<StreamedResponse> send(BaseRequest request) {
    if (storageOffline[0] && request.url.path.startsWith('/storage/v1/object/uploads/') && request.method != 'DELETE') {
      throw ClientException('SocketException: Failed host lookup: hub.test', request.url);
    }
    return hub.client.send(request);
  }
}
