// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// A tiny in-memory stand-in for the MERK hub (auth, tables, storage) so the
/// real app code can be tested end to end without touching the real hub.
class HttpFakeHub {
  final tests = <Map<String, dynamic>>[];
  final uploads = <String, Map<String, dynamic>>{};
  final storage = <String>{};

  /// Files taken off storage (Edit Date clean-up).
  final removed = <String>[];

  /// 1.0.0+18 r2: Storage moves done, as 'old -> new' (hub unfiled relink).
  final moves = <String>[];

  /// 1.0.0+18 r2: every uploads-row update fails once (app stops between
  /// the move and the row update).
  bool failRowUpdateOnce = false;
  // 1.0.0+18 r5 (BeeBoop r4 GR-10 probe switch): while set, every uploads-row PATCH gets this answer.
  (Map<String, dynamic>, int)? rowUpdateFail;
  // 1.0.0+18 r5 (BeeBoop r4 GR-10 probe switch): while true, uploads-row POST (upsert) gets 403 42501.
  bool rowWriteFail = false;

  /// 1.0.0+18 r3: file uploads whose path contains one of these are refused
  /// like the hub's row policy does (403 in the body).
  final refuseUpload = <String>{};

  /// 1.0.0+18 r4 F6: Storage answers file uploads and moves like an expired
  /// login: 400 with error InvalidJWT and this message (null = off).
  String? storageJwt;

  /// Make every uploads-row delete fail (clean-up order test).
  bool failRowDelete = false;

  /// The hub accepts the delete but removes nothing (row policy): returns no row.
  bool blockRowDelete = false;
  bool failProjectQuery = false;
  int projectQueries = 0;

  /// Test keys whose hub row update fails (partial send test).
  final failUpdateKeys = <String>{};
  final log = <String>[];
  String? lastSignInBody;

  /// When true every data call answers like an expired sign-in (401 JWT expired).
  bool expired = false;

  /// Expire after this many successful writes to `tests` (null = never).
  int? expireAfterTestWrites;
  int testWrites = 0;

  /// When true every call fails like a phone with no signal.
  bool offline = false;

  /// Master work orders. Null: every lookup answers WO-88 (older tests).
  /// Set: lookups by id or by wo_number answer only a match.
  List<Map<String, dynamic>>? workOrders;

  /// Work order lookups in order, e.g. `id=wo-1` or `wo_number=WO-88`.
  final woLookups = <String>[];

  /// 1.0.0+13: WO numbers written onto records, e.g. `wo-d=WO3-26-09999`.
  final woWrites = <String>[];

  /// The order= part of each work_orders lookup, e.g. created_at.asc,id.asc.
  final woOrders = <String>[];

  bool get _dead => expired || (expireAfterTestWrites != null && testWrites >= expireAfterTestWrites!);

  static const url = 'https://hub.test';
  static const key = 'sb_publishable_test';
  static const userId = '11111111-1111-1111-1111-111111111111';

  static String jwt({int expInSeconds = 3600}) {
    String b64(Map<String, dynamic> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
    final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + expInSeconds;
    return '${b64({'alg': 'HS256', 'typ': 'JWT'})}.${b64({'sub': userId, 'exp': exp, 'role': 'authenticated', 'email': 'cmerkley@merk.example.com'})}.sig';
  }

  static Map<String, dynamic> sessionJson() => {
    'access_token': jwt(),
    'token_type': 'bearer',
    'expires_in': 3600,
    'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
    'refresh_token': 'refresh-1',
    'user': {
      'id': userId,
      'aud': 'authenticated',
      'role': 'authenticated',
      'email': 'cmerkley@merk.example.com',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'created_at': '2026-01-01T00:00:00Z',
    },
  };

  late final http.Client client = MockClient((r) async {
    final resp = await _handle(r);
    return http.Response.bytes(resp.bodyBytes, resp.statusCode, headers: resp.headers, request: r);
  });

  http.Response _json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

  http.Response get _expiredRest => _json({'code': 'PGRST303', 'message': 'JWT expired', 'details': null, 'hint': null}, 401);

  Future<http.Response> _handle(http.Request r) async {
    final path = r.url.path;
    if (offline) throw http.ClientException('SocketException: Failed host lookup: hub.test');
    log.add('${r.method} $path');
    if (path.startsWith('/auth/v1/logout')) return http.Response('', 204);
    if (path.startsWith('/auth/v1/token')) {
      if (r.url.queryParameters['grant_type'] == 'password') {
        lastSignInBody = r.body;
        return _json(sessionJson());
      }
      return _json({'code': 'refresh_token_not_found', 'error_code': 'refresh_token_not_found', 'msg': 'Invalid Refresh Token: Refresh Token Not Found'}, 400);
    }
    if (path == '/storage/v1/object/uploads' && r.method == 'DELETE') {
      // storage remove(): the names come in the body.
      final names = ((jsonDecode(r.body) as Map)['prefixes'] as List).cast<String>();
      storage.removeAll(names);
      removed.addAll(names);
      return _json([
        for (final x in names) {'name': x},
      ]);
    }
    // 1.0.0+18 r2: Storage move and signed URL, answered like the hub
    // (errors as HTTP 400 with the code in the body).
    if (path == '/storage/v1/object/move' && r.method == 'POST') {
      if (storageJwt != null) return _json({'statusCode': '400', 'error': 'InvalidJWT', 'message': storageJwt}, 400); // 1.0.0+18 r4 F6
      if (_dead) return _json({'statusCode': '403', 'error': 'Unauthorized', 'message': 'jwt expired'}, 400);
      final b = jsonDecode(r.body) as Map;
      final from = b['sourceKey'] as String, to = b['destinationKey'] as String;
      if (!storage.contains(from)) return _json({'statusCode': '404', 'error': 'not_found', 'message': 'Object not found'}, 400);
      if (storage.contains(to)) return _json({'statusCode': '409', 'error': 'Duplicate', 'message': 'The resource already exists'}, 400);
      storage
        ..remove(from)
        ..add(to);
      moves.add('$from -> $to');
      return _json({'message': 'Successfully moved'});
    }
    if (path.startsWith('/storage/v1/object/sign/uploads/') && r.method == 'POST') {
      final name = path.substring('/storage/v1/object/sign/uploads/'.length);
      if (!storage.contains(name)) return _json({'statusCode': '404', 'error': 'not_found', 'message': 'Object not found'}, 400);
      return _json({'signedURL': '/object/sign/uploads/$name?token=t'});
    }
    if (path.startsWith('/storage/v1/object/uploads/')) {
      if (storageJwt != null && r.method != 'DELETE') return _json({'statusCode': '400', 'error': 'InvalidJWT', 'message': storageJwt}, 400); // 1.0.0+18 r4 F6
      if (_dead) return _json({'statusCode': '403', 'error': 'Unauthorized', 'message': 'jwt expired'}, 400);
      // 1.0.0+18 r3: a refused file (F4 tests).
      if (refuseUpload.any(path.contains)) return _json({'statusCode': '403', 'error': 'Unauthorized', 'message': 'new row violates row-level security policy'}, 400);
      storage.add(path.substring('/storage/v1/object/uploads/'.length));
      return _json({'Key': path, 'Id': 'x'});
    }
    if (path.startsWith('/rest/v1/')) {
      if (_dead) return _expiredRest;
      final table = path.substring('/rest/v1/'.length);
      final q = r.url.queryParameters;
      switch (table) {
        case 'profiles':
          return _json([
            {'id': userId, 'company_id': 'co-1'},
          ]);
        case 'work_orders':
          if (r.method == 'PATCH') {
            // 1.0.0+13: the typed WO written onto a Pending record.
            final id = (q['id'] ?? '').replaceFirst('eq.', '');
            final b = Map<String, dynamic>.from(jsonDecode(r.body) as Map);
            woWrites.add('$id=${b['wo_number']}');
            final list = workOrders;
            if (list == null) return _json([]);
            final i = list.indexWhere((w) => w['id'] == id);
            if (i < 0) return _json([]);
            list[i] = {...list[i], ...b};
            return _json([list[i]]);
          }
          final all = workOrders;
          if (all == null) {
            return _json([
              {'id': 'wo-1', 'project_id': 'pr-1', 'wo_number': 'WO-88'},
            ]);
          }
          final id = q['id']?.replaceFirst('eq.', '');
          if (q['order'] != null) woOrders.add(q['order']!);
          final raw = q['wo_number'] ?? '';
          final isLike = raw.startsWith('ilike.');
          final no = raw.isEmpty ? null : raw.replaceFirst('eq.', '').replaceFirst('ilike.', '');
          woLookups.add(id != null ? 'id=$id' : (isLike ? 'wo_number~$no' : 'wo_number=$no'));
          // ilike: case-insensitive, % is any text (as PostgREST does).
          final pat = isLike ? RegExp.escape(no!).replaceAll('%', '.*') : '';
          final like = isLike ? RegExp('^$pat\$', caseSensitive: false) : null;
          return _json([
            for (final w in all)
              if ((id != null && w['id'] == id) ||
                  (id == null && no != null && (like != null ? like.hasMatch((w['wo_number'] ?? '').toString()) : w['wo_number'] == no)))
                w,
          ]);
        case 'uploads':
          if (r.method == 'DELETE') {
            if (failRowDelete) return _json({'message': 'nope'}, 500);
            final key = (q['storage_path'] ?? '').replaceFirst('eq.', '');
            final had = uploads.containsKey(key);
            if (!blockRowDelete) uploads.remove(key);
            // Like the hub with return=representation: the deleted rows come back.
            return _json([
              if (had && !blockRowDelete) {'storage_path': key},
            ]);
          }
          if (r.method == 'GET' && (q['storage_path'] ?? '').startsWith('eq.')) {
            // 1.0.0+18 r3 F2: the relink's check for a row at the new path.
            final key = q['storage_path']!.replaceFirst('eq.', '');
            return _json([
              if (uploads.containsKey(key)) {'id': 'up-$key'},
            ]);
          }
          if (r.method == 'PATCH') {
            // 1.0.0+18 r2: relink step 2, the same row updated by storage_path.
            if (failRowUpdateOnce) {
              failRowUpdateOnce = false;
              return _json({'message': 'nope'}, 500);
            }
            if (rowUpdateFail != null) return _json(rowUpdateFail!.$1, rowUpdateFail!.$2); // 1.0.0+18 r5 test switch
            final key = (q['storage_path'] ?? '').replaceFirst('eq.', '');
            final row = uploads.remove(key);
            if (row == null) return _json([]);
            final b = Map<String, dynamic>.from(jsonDecode(r.body) as Map);
            final next = {...row, ...b};
            uploads[next['storage_path'] as String] = next;
            return _json([
              {'id': 'up-${next['storage_path']}'},
            ]);
          }
          if (rowWriteFail) return _json({'code': '42501', 'message': 'new row violates row-level security policy for table "uploads"', 'details': null, 'hint': null}, 403); // 1.0.0+18 r5 test switch
          final b = jsonDecode(r.body) as Map<String, dynamic>;
          uploads[b['storage_path'] as String] = b;
          return http.Response('', 201);
        case 'tests':
          if (r.method == 'GET') {
            if (!q.containsKey('details->>test_key')) {
              // Rows of the project, paged like the real hub (never more than
              // 1000 per call) so the old-file clean-up has to read every page.
              projectQueries++;
              if (failProjectQuery) return _json({'message': 'nope'}, 500);
              final pid = q['project_id']?.replaceFirst('eq.', '');
              final all = [
                for (final t in tests)
                  if (pid == null || t['project_id'] == pid) {'id': t['id'], 'details': t['details']},
              ];
              final off = int.tryParse(q['offset'] ?? '') ?? 0;
              final lim = (int.tryParse(q['limit'] ?? '') ?? 1000).clamp(0, 1000);
              return _json(all.skip(off).take(lim).toList());
            }
            final key = (q['details->>test_key'] ?? '').replaceFirst('eq.', '');
            final hit = tests.where((t) => (t['details'] as Map)['test_key'] == key).take(1).map((t) => {'id': t['id'], 'details': t['details']}).toList();
            return _json(hit);
          }
          if (r.method == 'DELETE') {
            // r7: like the hub with return=representation: the deleted rows come back.
            final key = (q['details->>test_key'] ?? '').replaceFirst('eq.', '');
            final gone = tests.where((t) => (t['details'] as Map)['test_key'] == key).toList();
            tests.removeWhere((t) => (t['details'] as Map)['test_key'] == key);
            return _json([for (final t in gone) {'id': t['id']}]);
          }
          final b = Map<String, dynamic>.from(jsonDecode(r.body) as Map);
          if (r.method == 'POST') {
            b['id'] = 'row-${tests.length + 1}-${testWrites + 1}';
            tests.add(b);
          } else if (r.method == 'PATCH') {
            if (failUpdateKeys.contains((b['details'] as Map?)?['test_key'])) return _json({'message': 'nope'}, 500);
            final id = (q['id'] ?? '').replaceFirst('eq.', '');
            final i = tests.indexWhere((t) => t['id'] == id);
            tests[i] = {...b, 'id': id};
          }
          testWrites++;
          return http.Response('', r.method == 'POST' ? 201 : 204);
      }
    }
    return http.Response('not found', 404);
  }

  SupabaseClient newClient() => SupabaseClient(url, key, httpClient: client, authOptions: const AuthClientOptions(autoRefreshToken: false));
}
