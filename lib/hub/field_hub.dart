import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models.dart' show isValidWo, normalizeWo;
import 'hub_merge.dart'; // ADD (1.0.0+19)
import 'mix_designs.dart'; // ADD (1.0.0+20)
import 'wo_specimens.dart'; // ADD (1.0.0+21)

/// Why a send did not go through.
enum SendFail {
  /// No signal / hub unreachable: keep it queued and resend later.
  offline,
  /// Not signed in to Master (Settings).
  signIn,
  /// The work order number is not in Master.
  noWorkOrder,
  /// Anything else the hub refused.
  refused,
}

/// 1.0.0+13: detail of a send that waits because its project has no number yet.
const waitingOnProjectDetail = 'waitingProject';
const waitingOnProjectMessage = 'Waiting on project. Saved, will send once the project number is in.';

/// 1.0.0+16: queue reason for an item sent with no Master record while a
/// real WO is typed; a retry sends it again once Master has that WO.
const awaitingWoDetail = 'awaitingWo';

/// 1.0.0+13: detail of a send held because the typed WO is already on a
/// different Master record (it is not written onto the linked Pending one).
const woOnOtherRecordDetail = 'woOnOtherRecord';

/// 1.0.0+14 r3: a send that waits behind a hub delete for the same day.
const heldForDeleteDetail = 'heldForDelete';
const heldForDeleteMessage = 'Hub delete failed, sends are held.';
const woOnOtherRecordMessage = 'That WO is already on another Master record. Check the WO number.';

class SendError implements Exception {
  const SendError(this.reason, [this.detail = '']);
  final SendFail reason;
  final String detail;

  String get message => detail == woOnOtherRecordDetail
      ? woOnOtherRecordMessage
      : detail == heldForDeleteDetail && reason == SendFail.refused
      ? heldForDeleteMessage
      : switch (reason) {
        SendFail.offline => 'Saved, will send when signal returns.',
        SendFail.signIn => 'Sign in to Master in Settings first.',
        SendFail.noWorkOrder => "That work order isn't in Master. Pick the day's work order from Master.",
        SendFail.refused => "Master didn't accept it. Try again.",
      };

  @override
  String toString() => 'SendError($reason $detail)';
}

/// Sorts a thrown error into the four plain reasons above.
///
/// Only "can't reach the hub" counts as offline: no network, a timeout, or a
/// real 5xx status from the hub or its gateway. A 4xx answer (413 too large,
/// duplicate key, permission, bad data) is a problem with that one item:
/// "refused", which is badged and retried later without blocking the queue.
SendError classifyError(Object e) {
  if (e is SendError) return e;
  final t = '$e'.toLowerCase();
  if (e is AuthException || t.contains('jwt expired') || t.contains('invalid jwt') || t.contains('not authenticated') || t.contains('sign_in')) {
    return SendError(SendFail.signIn, '$e');
  }
  // 1.0.0+18 r4 F6: Storage answers an expired login with 400 InvalidJWT in
  // several wordings ('"exp" claim timestamp check failed', 'Invalid Compact
  // JWS', ...). Signed out, so it is retried after sign-in, never refused.
  if (e is StorageException && ((e.error ?? '').toLowerCase() == 'invalidjwt' || t.contains('invalidjwt') || t.contains('exp" claim'))) {
    return SendError(SendFail.signIn, '$e');
  }
  final status = httpStatusOf(e);
  if (status != null) {
    if (status == 401) return SendError(SendFail.signIn, '$e');
    if (status >= 500 || status == 408 || status == 429) return SendError(SendFail.offline, '$e');
    if (t.contains('work order not found') || t.contains('no_work_order')) return SendError(SendFail.noWorkOrder, '$e');
    return SendError(SendFail.refused, '$e');
  }
  if (e is PostgrestException) {
    // A Postgres error code (23505 duplicate key, 42501 permission, ...)
    // means the hub answered: that item is refused, not offline.
    if (t.contains('work order not found') || t.contains('no_work_order')) return SendError(SendFail.noWorkOrder, '$e');
    return SendError(SendFail.refused, '$e');
  }
  if (e is SocketException ||
      e is TimeoutException ||
      e is HandshakeException ||
      t.contains('socketexception') ||
      t.contains('failed host lookup') ||
      t.contains('connection refused') ||
      t.contains('connection reset') ||
      t.contains('connection closed') ||
      t.contains('connection abort') ||
      t.contains('connection failed') ||
      t.contains('network is unreachable') ||
      t.contains('no address associated') ||
      t.contains('timed out') ||
      t.contains('timeoutexception') ||
      _gatewayText(t)) {
    return SendError(SendFail.offline, '$e');
  }
  if (t.contains('work order not found') || t.contains('no_work_order')) return SendError(SendFail.noWorkOrder, '$e');
  return SendError(SendFail.refused, '$e');
}

/// The HTTP status the hub answered with, when the error carries one.
int? httpStatusOf(Object e) {
  if (e is StorageException) return int.tryParse(e.statusCode ?? '');
  if (e is FunctionException) return e.status;
  if (e is PostgrestException) {
    final c = e.code ?? '';
    if (RegExp(r'^[1-5]\d\d$').hasMatch(c)) return int.parse(c);
    return null;
  }
  // http ClientException / plain text: only an explicit "status 413" style.
  final m = RegExp(r'(?:status(?:\s*code)?|http|code)\s*[:=]?\s*([1-5]\d\d)\b').firstMatch('$e'.toLowerCase());
  return m == null ? null : int.parse(m[1]!);
}

/// Gateway pages with no status object (HTML from the proxy).
bool _gatewayText(String t) =>
    t.contains('502 bad gateway') || t.contains('503 service unavailable') || t.contains('504 gateway time') ||
    t.contains('bad gateway') && !t.contains('duplicate') || t.contains('gateway timeout') || t.contains('service unavailable') ||
    t.contains('upstream connect error') || t.contains('upstream request timeout');

/// Where a record lands in the hub.
class HubTarget {
  const HubTarget({required this.companyId, required this.userId, this.projectId, this.workOrderId});
  final String companyId;
  final String userId;
  final String? projectId;
  final String? workOrderId;
}

/// What one hub write needs. Two rows per sample: the full record for the
/// hub / Master and a vital-only one for Review.
class HubRecord {
  const HubRecord({required this.recordType, required this.testKey, required this.details, this.sampleId, this.testDate});
  final String recordType;
  final String testKey;
  final Map<String, dynamic> details;
  final String? sampleId;
  final String? testDate;
}

class HubFile {
  const HubFile({required this.name, required this.bytes, required this.mime, required this.note});
  final String name;
  final Uint8List bytes;
  final String mime;
  final String note;
}

/// The only hub writer in Crete Pro. Uses the publishable key plus the
/// inspector's own session (RLS), never a server key. Every row is keyed by a
/// stable `details.test_key`, so a resend (offline retry, day send after a
/// single send) updates the same row and never makes a duplicate.
abstract class HubGateway {
  bool get signedIn;
  Future<HubTarget> resolve({String? workOrderId, String woNumber = '', bool requireWorkOrder = true});
  Future<String> uploadFile(HubTarget target, String path, HubFile file);
  Future<void> upsert(HubTarget target, HubRecord record);

  /// Removes this inspector's Crete Pro rows with these test keys (the full
  /// sample row and its Review row). Deleting rows that are already gone is
  /// fine, so a queued retry never errors.
  Future<void> deleteRows(List<String> testKeys);

  /// Removes this inspector's uploaded pictures for one sample (truck ticket,
  /// mix design, cylinders): storage files and their uploads rows. Already
  /// gone is fine.
  Future<void> deleteSampleFiles(String sampleId);
}

/// 1.0.0+18 r2 (hub unfiled folder, migration 17, RELINK_DESIGN 3.1-3.3): a
/// file sent with no project sits at {company_id}/unfiled/{uid}/{file_name};
/// once the project is known it is moved to the project folder and its same
/// uploads row is updated in place (never a second row).
abstract class HubFileRelink {
  /// Moves the unfiled file at [oldPath] into [target]'s project folder and
  /// updates its uploads row by storage_path. Returns the new storage path,
  /// or null when the file is on neither path (send it again). Safe to repeat.
  Future<String?> relinkFile(HubTarget target, String oldPath);

  /// Uploads [file] at exactly [path] (a path [relinkFile] returned) and
  /// upserts its row on storage_path.
  Future<String> uploadAt(HubTarget target, String path, HubFile file);
}

/// 1.0.0+18 r2: a storage path in the hub unfiled folder.
bool isUnfiledPath(String path) {
  final parts = path.split('/');
  return parts.length >= 4 && parts[1] == 'unfiled';
}

class SupabaseHubGateway implements HubGateway, HubFileRelink, HubSampleReader, HubMixDesigns, HubWorkOrderSpecimens { // 1.0.0+18 r2: + HubFileRelink; 1.0.0+19: + HubSampleReader; 1.0.0+20: + HubMixDesigns; 1.0.0+21: + HubWorkOrderSpecimens
  SupabaseHubGateway({this.client});
  final SupabaseClient? client;
  SupabaseClient get _c => client ?? Supabase.instance.client;

  /// Hub enum value. 'field' is already on merk_app; a 'crete_pro' value would
  /// need hub SQL (Chris's approval), so the row says Crete Pro in details.
  static const app = 'field';

  @override
  bool get signedIn {
    try {
      return _c.auth.currentUser != null;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<HubTarget> resolve({String? workOrderId, String woNumber = '', bool requireWorkOrder = true}) async {
    final user = _c.auth.currentUser;
    if (user == null) throw const SendError(SendFail.signIn);
    try {
      final profile = await _c.from('profiles').select('id, company_id').eq('id', user.id).maybeSingle();
      final companyId = profile?['company_id'] as String?;
      if (companyId == null) throw const SendError(SendFail.signIn);
      Map<String, dynamic>? wo;
      if (workOrderId != null && workOrderId.isNotEmpty) {
        wo = await _c.from('work_orders').select('id, project_id, wo_number').eq('id', workOrderId).maybeSingle();
        // 1.0.0+13: a day linked to a Master record always sends to that
        // record by its id, whatever WO is typed. A typed real WO is written
        // onto a Pending record as its real WO number. It stops only when the
        // record already has a different real WO.
        final typed = normalizeWo(woNumber);
        if (wo != null && isValidWo(typed)) {
          final current = (wo['wo_number'] ?? '').toString();
          if (isValidWo(current)) {
            // 1.0.0+18 r2 (BeeBoop under Chris: a missing, unmatched or
            // rejected WO never holds a send): a linked record with a
            // different real WO no longer holds; the send goes to the linked
            // record and nothing is written onto it.
          } else if (!await _onOtherRecord(companyId, typed, workOrderId)) {
            // 1.0.0+18 r2: a typed WO already on another Master record no
            // longer holds the send. It is still not written onto this
            // Pending record (data kept as is); the send goes to the linked
            // record.
            try {
              final done = await _c.from('work_orders').update({'wo_number': typed}).eq('id', workOrderId).select('id, project_id, wo_number');
              if (done.isNotEmpty) wo = Map<String, dynamic>.from(done.first);
            } catch (e) {
              // The send still goes to the linked record; only no signal or
              // signed out stops it (the WO is written on the next send).
              final err = classifyError(e);
              if (err.reason == SendFail.offline || err.reason == SendFail.signIn) throw err;
            }
          }
        }
      }
      if (wo == null && woNumber.trim().isNotEmpty) {
        // r5: same lookup as a linked day, so the W03-… form is found too.
        wo = isValidWo(woNumber)
            ? await _findByNumber(companyId, woNumber)
            : await _c.from('work_orders').select('id, project_id, wo_number').eq('company_id', companyId).eq('wo_number', woNumber.trim()).order('created_at', ascending: true).order('id', ascending: true).limit(1).maybeSingle();
      }
      if (wo == null) {
        // 1.0.0+16 (Chris, Dec 15 8:24 PM): a sample or day-notes send is never
        // held for a missing or unmatched Master WO. It goes now without a
        // link; when the WO is filled in later it goes again, linked.
        // 1.0.0+18 (Chris, Dec 16): a pickup is not held either (the r5 pickup
        // hold is gone); it goes now and links when Master has the WO.
        return HubTarget(companyId: companyId, userId: user.id);
      }
      return HubTarget(companyId: companyId, userId: user.id, projectId: wo['project_id'] as String?, workOrderId: wo['id'] as String?);
    } catch (e) {
      throw classifyError(e);
    }
  }

  /// 1.0.0+13: a Master record other than [workOrderId] has this WO (any
  /// case, spaces around it, or the W0 zero form: every form normalizeWo
  /// treats as the same number) and is on a different project or a different
  /// date (work_date, the date Pick from Master uses). Same project and same
  /// date is the same job with another skill (e.g. nuke + concrete), not a
  /// duplicate. A record with a date on one side only counts as different.
  Future<bool> _onOtherRecord(String companyId, String woNumber, String workOrderId) async {
    final tidy = normalizeWo(woNumber);
    // Case-insensitive lookup on the digits, then the same rule as everywhere
    // else (normalizeWo) decides which rows really are this WO.
    final like = isValidWo(tidy) ? '%${tidy.substring(2)}%' : woNumber.trim();
    final rows = isValidWo(tidy)
        ? await _c.from('work_orders').select('id, project_id, work_date, wo_number').eq('company_id', companyId).ilike('wo_number', like)
        : await _c.from('work_orders').select('id, project_id, work_date, wo_number').eq('company_id', companyId).eq('wo_number', woNumber.trim());
    final others = <Map<String, dynamic>>[];
    for (final r in rows as List) {
      final m = Map<String, dynamic>.from(r as Map);
      if (m['id'].toString() == workOrderId) continue;
      final stored = (m['wo_number'] ?? '').toString();
      if (normalizeWo(stored) == tidy || stored.trim() == woNumber.trim()) others.add(m);
    }
    if (others.isEmpty) return false;
    final linked = await _c.from('work_orders').select('id, project_id, work_date').eq('id', workOrderId).maybeSingle();
    return others.any((o) => o['project_id'] != linked?['project_id'] || _dayOf(o['work_date']) != _dayOf(linked?['work_date']));
  }

  static String _dayOf(Object? v) => v == null ? '' : '$v'.split('T').first;

  /// The Master record with exactly this WO number (typed form first, then
  /// the tidied form). 1.0.0+13: several records for the number are the same
  /// job (same project and same date) -> the oldest by created_at, then by
  /// id, always; different jobs -> null (held, never guessed).
  Future<Map<String, dynamic>?> _findByNumber(String companyId, String woNumber) async {
    final names = <String>{woNumber.trim(), normalizeWo(woNumber)};
    // r5: Master may store the zero form (W03-…) for the letter form (WO3-…).
    // Only the spot right after the W treats O and 0 as the same.
    final tidy = normalizeWo(woNumber);
    if (isValidWo(tidy)) names.add('W0${tidy.substring(2)}');
    final hits = <String, Map<String, dynamic>>{};
    for (final n in names) {
      final rows = await _c.from('work_orders').select('id, project_id, wo_number, work_date, created_at').eq('company_id', companyId).eq('wo_number', n);
      for (final r in rows as List) {
        final m = Map<String, dynamic>.from(r as Map);
        hits[m['id'].toString()] = m;
      }
    }
    if (hits.isEmpty) return null;
    final list = hits.values.toList();
    final first = list.first;
    final sameJob = list.every((h) => h['project_id'] == first['project_id'] && _dayOf(h['work_date']) == _dayOf(first['work_date']));
    if (!sameJob) return null; // different jobs: don't guess
    list.sort((a, b) {
      final c = (a['created_at'] ?? '').toString().compareTo((b['created_at'] ?? '').toString());
      return c != 0 ? c : a['id'].toString().compareTo(b['id'].toString());
    });
    return list.first;
  }

  @override
  Future<String> uploadFile(HubTarget t, String name, HubFile file) async {
    // 1.0.0+18 r2 (Chris, Dec 16: "leave nothing"; hub unfiled folder,
    // migration 17): no project = the inspector's own unfiled folder, row
    // with no project and no work order. A project = the project folder, as
    // before.
    final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final path = t.projectId == null ? '${t.companyId}/unfiled/${t.userId}/$safe' : '${t.companyId}/${t.projectId}/$safe';
    return uploadAt(t, path, file);
  }

  /// 1.0.0+18 r2: the upload itself, at an exact path (unchanged steps).
  @override
  Future<String> uploadAt(HubTarget t, String path, HubFile file) async {
    final safe = path.split('/').last;
    final unfiled = t.projectId == null;
    try {
      await _c.storage.from('uploads').uploadBinary(path, file.bytes, fileOptions: FileOptions(contentType: file.mime, upsert: true));
      await _c.from('uploads').upsert({
        'company_id': t.companyId,
        'project_id': t.projectId,
        'work_order_id': unfiled ? null : t.workOrderId,
        // uploaded_by: the hub guard wants the path uid = uploaded_by; the
        // app already sends its own uid.
        'uploaded_by': t.userId,
        'storage_path': path,
        'file_name': safe,
        'mime_type': file.mime,
        'size_bytes': file.bytes.length,
        'note': file.note,
      }, onConflict: 'storage_path');
      return path;
    } catch (e) {
      throw classifyError(e);
    }
  }

  /// 1.0.0+18 r2 (RELINK_DESIGN 3.3): step 1 move the file, step 2 update
  /// the same row by storage_path. Never inserts a row.
  @override
  Future<String?> relinkFile(HubTarget t, String oldPath) async {
    if (t.projectId == null || !isUnfiledPath(oldPath)) return oldPath;
    final parts = oldPath.split('/');
    final name = parts.sublist(3).join('/');
    var newPath = '${parts[0]}/${t.projectId}/$name';
    final bucket = _c.storage.from('uploads');
    try {
      try {
        await bucket.move(oldPath, newPath);
      } on StorageException catch (e) {
        if (_isDuplicate(e)) {
          // A different file already has this name in the project folder:
          // never overwrite or delete either one.
          newPath = '${parts[0]}/${t.projectId}/unfiled-${parts[2]}/$name';
          debugPrint('Crete Pro relink $oldPath: project path taken (409), moved to alt path $newPath'); // 1.0.0+18 r3 F1
          try {
            await bucket.move(oldPath, newPath);
          } on StorageException catch (e2) {
            if (!_isNotFound(e2) || !await _exists(newPath)) {
              if (_isNotFound(e2)) return null;
              rethrow;
            }
          }
        } else if (_isNotFound(e)) {
          // Moved on an earlier try? Then only the row is left to update.
          // 1.0.0+18 r3 F3: the inspector's own alt path first (it carries
          // the uid, so a file there is ours), then the project path (which
          // may hold someone else's file of the same name).
          final alt = '${parts[0]}/${t.projectId}/unfiled-${parts[2]}/$name';
          if (await _exists(alt)) {
            newPath = alt;
          } else if (!await _exists(newPath)) {
            debugPrint('Crete Pro relink $oldPath: source gone (404), on neither path; sent again'); // 1.0.0+18 r3 F1
            return null;
          }
          debugPrint('Crete Pro relink $oldPath: source gone (404), already at $newPath'); // 1.0.0+18 r3 F1
        } else {
          rethrow;
        }
      }
      final done = await _c.from('uploads').update({'project_id': t.projectId, 'work_order_id': t.workOrderId, 'storage_path': newPath}).eq('storage_path', oldPath).select('id');
      if ((done as List).isEmpty) {
        // 1.0.0+18 r3 F2 (RELINK_DESIGN 3.3 step 2): confirm the row is at the
        // new path. None: log it and stop here, so nothing upserts (inserts)
        // a row there; the phone keeps its copy and its unfiled record.
        final there = await _c.from('uploads').select('id').eq('storage_path', newPath);
        if ((there as List).isEmpty) {
          debugPrint('Crete Pro relink $oldPath: no uploads row at $newPath; not filed, no row added'); // 1.0.0+18 r3 F2
          throw SendError(SendFail.refused, 'relink: no uploads row at $newPath');
        }
        // Already relinked on an earlier try (row at the new path), or not
        // this inspector's row: nothing more to do either way.
        debugPrint('Crete Pro relink $oldPath: row not updated (already moved or not mine)');
      }
      return newPath;
    } catch (e) {
      throw classifyError(e);
    }
  }

  static bool _isNotFound(StorageException e) => e.statusCode == '404' || e.message.toLowerCase().contains('not found');
  static bool _isDuplicate(StorageException e) => e.statusCode == '409' || e.message.toLowerCase().contains('already exists') || e.message.toLowerCase().contains('duplicate');

  Future<bool> _exists(String path) async {
    try {
      await _c.storage.from('uploads').createSignedUrl(path, 60);
      return true;
    } on StorageException catch (e) {
      if (_isNotFound(e)) return false;
      rethrow;
    }
  }

  @override
  Future<void> upsert(HubTarget t, HubRecord r) async {
    final row = {
      'company_id': t.companyId,
      'project_id': t.projectId,
      'work_order_id': t.workOrderId,
      'app': app,
      'record_type': r.recordType,
      'sample_id': r.sampleId,
      'test_date': r.testDate,
      'inspector_id': t.userId,
      'details': {...r.details, 'test_key': r.testKey},
    };
    try {
      final existing = await _c
          .from('tests')
          .select('id')
          .eq('company_id', t.companyId)
          .eq('app', app)
          .eq('record_type', r.recordType)
          .eq('inspector_id', t.userId)
          .eq('details->>test_key', r.testKey)
          .limit(1)
          .maybeSingle();
      if (existing != null) {
        await _c.from('tests').update(row).eq('id', existing['id'] as String);
      } else {
        await _c.from('tests').insert(row);
      }
    } catch (e) {
      throw classifyError(e);
    }
  }

  /// Record type for a test key: a second lock on deletes (RLS is the first).
  static String recordTypeForKey(String k) => k.startsWith('review-')
      ? 'concrete_sample_review'
      : k.startsWith('pickup-')
          ? 'pickup_request'
          : k.startsWith('daynotes-')
              ? 'field_day_notes'
              : 'concrete_sample';

  Future<String> _companyId(String userId) async {
    final profile = await _c.from('profiles').select('company_id').eq('id', userId).maybeSingle();
    final id = profile?['company_id'] as String?;
    if (id == null) throw const SendError(SendFail.signIn);
    return id;
  }

  @override
  Future<void> deleteRows(List<String> testKeys) async {
    final user = _c.auth.currentUser;
    if (user == null) throw const SendError(SendFail.signIn);
    try {
      final companyId = await _companyId(user.id);
      for (final k in testKeys) {
        final gone = await _c
            .from('tests')
            .delete()
            .eq('company_id', companyId)
            .eq('app', app)
            .eq('record_type', recordTypeForKey(k))
            .eq('inspector_id', user.id)
            .eq('details->>test_key', k)
            .select('id');
        debugPrint('Crete Pro delete $k: ${(gone as List).length} row(s)');
      }
    } catch (e) {
      throw classifyError(e);
    }
  }

  @override
  Future<void> deleteSampleFiles(String sampleId) async {
    final user = _c.auth.currentUser;
    if (user == null) throw const SendError(SendFail.signIn);
    try {
      final companyId = await _companyId(user.id);
      final rows = await _c
          .from('uploads')
          .select('id, storage_path')
          .eq('company_id', companyId)
          .eq('uploaded_by', user.id)
          .like('storage_path', '%/crete-pro-%-$sampleId-%');
      final list = [for (final r in rows as List) Map<String, dynamic>.from(r as Map)];
      final paths = [for (final r in list) r['storage_path'] as String];
      if (paths.isNotEmpty) await _c.storage.from('uploads').remove(paths);
      for (final r in list) {
        await _c.from('uploads').delete().eq('id', r['id'] as String);
      }
      debugPrint('Crete Pro delete files for $sampleId: ${paths.length}');
    } catch (e) {
      throw classifyError(e);
    }
  }

  /// ADD (1.0.0+19): read-only. This inspector's concrete_sample rows for
  /// these Crete sample ids (details.test_key), with updated_at.
  @override
  Future<List<Map<String, dynamic>>> readSampleRows(List<String> testKeys) async {
    if (testKeys.isEmpty) return const [];
    final user = _c.auth.currentUser;
    if (user == null) throw const SendError(SendFail.signIn);
    try {
      final rows = await _c
          .from('tests')
          .select('id, details, updated_at')
          .eq('app', app)
          .eq('record_type', 'concrete_sample')
          .eq('inspector_id', user.id)
          .or([for (final k in testKeys) 'details->>test_key.eq."${k.replaceAll('"', '')}"'].join(','));
      return [
        for (final r in rows as List)
          if (testKeys.contains('${((r as Map)['details'] as Map?)?['test_key'] ?? ''}') &&
              (r['details'] as Map?)?['schema'] == 'merk_crete_pro_concrete_sample_v1')
          {
            'test_key': '${(r['details'] as Map?)?['test_key'] ?? ''}',
            'details': r['details'] is Map ? Map<String, dynamic>.from(r['details'] as Map) : <String, dynamic>{},
            'updated_at': r['updated_at']?.toString(),
          },
      ];
    } catch (e) {
      throw classifyError(e);
    }
  }

  // ---------- ADD (1.0.0+20): shared mix designs (public.mix_designs) ----------

  @override
  Future<List<Map<String, dynamic>>> readMixDesigns(List<String> projectIds) async {
    if (projectIds.isEmpty) return const [];
    if (_c.auth.currentUser == null) throw const SendError(SendFail.signIn);
    try {
      final rows = await _c.from('mix_designs').select().inFilter('project_id', projectIds);
      return [for (final r in rows as List) Map<String, dynamic>.from(r as Map)];
    } catch (e) {
      throw classifyError(e);
    }
  }

  @override
  Future<String?> projectOfWorkOrder(String workOrderId) async {
    if (workOrderId.isEmpty) return null;
    if (_c.auth.currentUser == null) throw const SendError(SendFail.signIn);
    try {
      final wo = await _c.from('work_orders').select('project_id').eq('id', workOrderId).maybeSingle();
      return wo?['project_id'] as String?;
    } catch (e) {
      throw classifyError(e);
    }
  }

  /// The unique key is an expression index (company_id, project_id,
  /// lower(btrim(mix_id))), which PostgREST cannot name in on_conflict, so
  /// this reads the project's row for the mix ID first, then updates it or
  /// inserts a new one. Blank values are never sent (see hubRowFromSavedMix).
  @override
  Future<String?> pushMixDesign(String projectId, Map<String, dynamic> row, {List<String> workOrderIds = const []}) async {
    if (_c.auth.currentUser == null) throw const SendError(SendFail.signIn);
    final mixId = '${row['mix_id'] ?? ''}'.trim();
    if (projectId.isEmpty || mixId.isEmpty) return null;
    try {
      final existing = await _c.from('mix_designs').select('id, mix_id, work_order_ids').eq('project_id', projectId);
      Map<String, dynamic>? hit;
      for (final r in existing as List) {
        final m = Map<String, dynamic>.from(r as Map);
        if ('${m['mix_id'] ?? ''}'.trim().toLowerCase() == mixId.toLowerCase()) {
          hit = m;
          break;
        }
      }
      final body = Map<String, dynamic>.from(row)..['mix_id'] = mixId;
      if (hit != null) {
        final ids = [for (final w in (hit['work_order_ids'] as List? ?? const [])) '$w'];
        for (final w in workOrderIds) {
          if (w.isNotEmpty && !ids.contains(w)) ids.add(w);
        }
        if (workOrderIds.isNotEmpty) body['work_order_ids'] = ids;
        body.remove('source'); // keep who first wrote the row
        await _c.from('mix_designs').update(body).eq('id', hit['id'] as String);
        return hit['id'] as String?;
      }
      body['project_id'] = projectId;
      if (workOrderIds.isNotEmpty) {
        body['work_order_id'] = workOrderIds.first;
        body['work_order_ids'] = workOrderIds;
      }
      final ins = await _c.from('mix_designs').insert(body).select('id');
      return ins.isEmpty ? null : ins.first['id'] as String?;
    } catch (e) {
      throw classifyError(e);
    }
  }

  // ---------- ADD (1.0.0+21): work order Test specimens (read only) ----------

  @override
  Future<List<Map<String, dynamic>>> readWorkOrderSpecimens(List<String> workOrderIds) async {
    if (workOrderIds.isEmpty) return const [];
    if (_c.auth.currentUser == null) throw const SendError(SendFail.signIn);
    try {
      final rows = await _c.from('work_orders').select('id, details, work_instructions').inFilter('id', workOrderIds);
      return [for (final r in rows as List) Map<String, dynamic>.from(r as Map)];
    } catch (e) {
      throw classifyError(e);
    }
  }
}
