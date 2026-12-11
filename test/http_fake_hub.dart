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
    if (path.startsWith('/storage/v1/object/uploads/')) {
      if (_dead) return _json({'statusCode': '403', 'error': 'Unauthorized', 'message': 'jwt expired'}, 400);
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
          final all = workOrders;
          if (all == null) {
            return _json([
              {'id': 'wo-1', 'project_id': 'pr-1', 'wo_number': 'WO-88'},
            ]);
          }
          final id = q['id']?.replaceFirst('eq.', '');
          final no = q['wo_number']?.replaceFirst('eq.', '');
          woLookups.add(id != null ? 'id=$id' : 'wo_number=$no');
          return _json([
            for (final w in all)
              if ((id != null && w['id'] == id) || (id == null && no != null && w['wo_number'] == no)) w,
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
