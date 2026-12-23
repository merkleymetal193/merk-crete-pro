import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'remote/remote_service.dart';
import 'hub/field_hub.dart';
import 'hub/hub_merge.dart'; // ADD (1.0.0+19)
import 'hub/mix_designs.dart'; // ADD (1.0.0+20)
import 'hub/wo_specimens.dart'; // ADD (1.0.0+21)
import 'models.dart';
import 'pickup/hooks.dart';
import 'pickup/from_day.dart' show refreshPickupCasts;
import 'pickup/models.dart' as pk;
import 'pickup/report.dart' as pkr;
import 'pickup/share_out.dart' show combinedPickupMap, renderMapCard;
import 'report.dart';
import 'send_wo.dart';
import 'test_info.dart';
import 'voice/voice_engine.dart';

/// One thing waiting to go to the hub.
class OutboxItem {
  OutboxItem({required this.kind, required this.id, DateTime? queuedAt, this.lastError = '', this.attempts = 0, this.lastAttemptAt}) : queuedAt = queuedAt ?? DateTime.now();
  /// sample | daynotes | pickup | delete (hub rows + pictures of a deleted
  /// sample) | pickupdelete (hub row of a permanently deleted pickup)
  final String kind;
  final String id;
  final DateTime queuedAt;
  String lastError;

  /// Hub answers that refused this item (4xx). Each one waits longer before
  /// the next try; it never blocks the items behind it.
  int attempts;
  DateTime? lastAttemptAt;

  /// Refused items wait 1, 2, 4 ... up to 60 minutes between tries.
  bool dueAt(DateTime now) {
    if (lastError != SendFail.refused.name || attempts == 0 || lastAttemptAt == null) return true;
    final wait = Duration(minutes: attempts >= 7 ? 60 : (1 << (attempts - 1)));
    return !now.isBefore(lastAttemptAt!.add(wait));
  }

  Map<String, dynamic> toJson() => {
        'kind': kind,
        'id': id,
        'queuedAt': queuedAt.toIso8601String(),
        'lastError': lastError,
        if (attempts > 0) 'attempts': attempts,
        if (lastAttemptAt != null) 'lastAttemptAt': lastAttemptAt!.toIso8601String(),
      };
  factory OutboxItem.fromJson(Map<String, dynamic> j) => OutboxItem(
        kind: '${j['kind']}',
        id: '${j['id']}',
        queuedAt: DateTime.tryParse('${j['queuedAt']}'),
        lastError: '${j['lastError'] ?? ''}',
        attempts: (j['attempts'] as num?)?.toInt() ?? 0,
        lastAttemptAt: DateTime.tryParse('${j['lastAttemptAt'] ?? ''}'),
      );
}

/// Result of a send button.
class SendOutcome {
  const SendOutcome({this.sent = 0, this.skipped = 0, this.queued = 0, this.failed = 0, this.notesSent = false, this.error});
  final int sent;
  final int skipped;
  final int queued;
  /// Samples the hub refused this time (not queued).
  final int failed;
  /// Day Notes went out with this send.
  final bool notesSent;
  final SendError? error;
  bool get ok => error == null;
}

class FieldStore extends ChangeNotifier {
  FieldStore({HubGateway? hub, this.documentsDir, RemoteService? remote, VoiceEngine? voice})
      : hub = hub ?? SupabaseHubGateway(),
        remote = remote ?? RemoteService(),
        voice = voice ?? VoiceEngine();

  final HubGateway hub;
  final RemoteService remote;
  final VoiceEngine voice;

  /// Tests set this so photos land in a temp folder.
  final Directory? documentsDir;

  List<FieldProject> projects = [];
  List<SavedMix> mixes = [];
  List<UwMeasure> measures = [];
  List<OutboxItem> outbox = [];
  String? remoteButtonId;
  bool remoteEnabled = true;
  bool loaded = false;

  /// Pickup app data (same screens as MERK Pickup) lives in its own store;
  /// Crete Pro's Settings edits its dispatch email.
  static const key = 'merk_crete_pro_store_v1';

  // ---------- persistence ----------

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw != null && raw.isNotEmpty) {
      try {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        projects = [for (final p in (j['projects'] as List? ?? const [])) FieldProject.fromJson(Map<String, dynamic>.from(p as Map))];
        mixes = [for (final m in (j['mixes'] as List? ?? const [])) SavedMix.fromJson(Map<String, dynamic>.from(m as Map))];
        measures = [for (final m in (j['measures'] as List? ?? const [])) UwMeasure.fromJson(Map<String, dynamic>.from(m as Map))];
        outbox = [for (final o in (j['outbox'] as List? ?? const [])) OutboxItem.fromJson(Map<String, dynamic>.from(o as Map))];
        remoteButtonId = j['flicButtonId'] as String?;
        remoteEnabled = j['flicEnabled'] != false;
        sentPickups = {for (final x in (j['sentPickups'] as List? ?? const [])) '$x'};
        final pkeys = j['pickupKeys'];
        if (pkeys is Map) pickupKeys = {for (final e in pkeys.entries) '${e.key}': [for (final k in (e.value as List)) '$k']};
        final plinks = j['pickupLinks'];
        if (plinks is Map) pickupLinks = {for (final e in plinks.entries) '${e.key}': '${e.value}'};
        final ddays = j['deleteDays'];
        if (ddays is Map) deleteDays = {for (final e in ddays.entries) '${e.key}': '${e.value}'};
        final pgone = j['pickupRemoved'];
        if (pgone is Map) {
          pickupRemoved = {
            for (final e in pgone.entries) '${e.key}': [for (final x in (e.value as List)) Map<String, dynamic>.from(x as Map)],
          };
        }
        // 1.0.0+18 r2: files waiting in the hub unfiled folder.
        final uf = j['unfiledFiles'];
        if (uf is Map) unfiledFiles = {for (final e in uf.entries) '${e.key}': '${e.value}'};
        // 1.0.0+18 r3 F4: files the hub refused (logged once, not retried).
        final rf = j['refusedFiles'];
        if (rf is List) refusedFiles = {for (final x in rf) '$x'};
        // ADD (1.0.0+19): hub-merge state (last synced spoken fields per sample).
        final hm = j['hubMerge'];
        if (hm is Map) {
          hubMerge = {
            for (final e in hm.entries)
              if (e.value is Map) '${e.key}': {for (final f in (e.value as Map).entries) '${f.key}': '${f.value}'},
          };
        }
        // ADD (1.0.0+20): Hub mix links.
        final hml = j['hubMixLinks'];
        if (hml is Map) {
          hubMixLinks = {for (final e in hml.entries) if (e.value is Map) '${e.key}': HubMixLink.fromJson(Map<String, dynamic>.from(e.value as Map))};
        }
        final ams = j['autoMixSamples'];
        if (ams is List) autoMixSamples.addAll([for (final x in ams) '$x']);
        // ADD (1.0.0+21): work order specimen plans per day, and what Crete
        // put on each sample by itself.
        final wsp = j['woSpecimens'];
        if (wsp is Map) {
          woSpecimens = {
            for (final e in wsp.entries)
              if (e.value is Map)
                '${e.key}': {
                  'wo': '${(e.value as Map)['wo'] ?? ''}',
                  'plans': [for (final x in ((e.value as Map)['plans'] as List? ?? const [])) if (x is Map) SpecimenPlan.fromJson(Map<String, dynamic>.from(x))],
                },
          };
        }
        final asp = j['autoSpecimens'];
        if (asp is Map) autoSpecimens = {for (final e in asp.entries) '${e.key}': '${e.value}'};
        final pr = j['pickupRoutes'];
        if (pr is Map) {
          pickupRoutes = {
            for (final e in pr.entries)
              '${e.key}': [for (final pt in (e.value as List)) [for (final v in (pt as List)) (v as num).toDouble()]],
          };
        }
      } catch (_) {
        // Never lose data: keep the unreadable copy.
        await prefs.setString('${key}_backup_${DateTime.now().millisecondsSinceEpoch}', raw);
      }
    }
    remote.onPersist = () {
      remoteButtonId = remote.buttonId;
      remoteEnabled = remote.enabled;
      save();
    };
    _applyHubUnitWeights(); // ADD (1.0.0+19)
    loaded = true;
    notifyListeners();
    unawaited(pullHubEdits()); // ADD (1.0.0+19): app load pulls Master Pocket Mode edits
    autoApplyWoSpecimens(); // ADD (1.0.0+21): saved work order plans, offline too
    unawaited(pullHubMixes()); // ADD (1.0.0+20): app load pulls Hub mix designs
  }

  Future<void> startRemote() => remote.start(savedId: remoteButtonId, enabled: remoteEnabled);

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      key,
      jsonEncode({
        'projects': [for (final p in projects) p.toJson()],
        'mixes': [for (final m in mixes) m.toJson()],
        'measures': [for (final m in measures) m.toJson()],
        'outbox': [for (final o in outbox) o.toJson()],
        'flicButtonId': remoteButtonId,
        'flicEnabled': remoteEnabled,
        'pickupRoutes': pickupRoutesJson(),
        'sentPickups': sentPickups.toList(),
        'pickupKeys': pickupKeys,
        if (pickupLinks.isNotEmpty) 'pickupLinks': pickupLinks,
        if (deleteDays.isNotEmpty) 'deleteDays': deleteDays,
        if (pickupRemoved.isNotEmpty) 'pickupRemoved': pickupRemoved,
        if (unfiledFiles.isNotEmpty) 'unfiledFiles': unfiledFiles, // 1.0.0+18 r2
        if (refusedFiles.isNotEmpty) 'refusedFiles': refusedFiles.toList(), // 1.0.0+18 r3 F4
        if (hubMerge.isNotEmpty) 'hubMerge': hubMerge, // ADD (1.0.0+19)
        if (hubMixLinks.isNotEmpty) 'hubMixLinks': {for (final e in hubMixLinks.entries) e.key: e.value.toJson()}, // ADD (1.0.0+20)
        if (autoMixSamples.isNotEmpty) 'autoMixSamples': autoMixSamples.toList(), // ADD (1.0.0+20)
        if (woSpecimens.isNotEmpty)
          'woSpecimens': {
            for (final e in woSpecimens.entries) e.key: {'wo': e.value['wo'], 'plans': [for (final p in e.value['plans'] as List<SpecimenPlan>) p.toJson()]},
          }, // ADD (1.0.0+21)
        if (autoSpecimens.isNotEmpty) 'autoSpecimens': autoSpecimens, // ADD (1.0.0+21)
      }),
    );
  }

  /// Call after any edit: redraws and saves right away.
  Future<void> changed() async {
    autoApplyWoSpecimens(); // ADD (1.0.0+21): e.g. a ticket or mix pick just named the sample's mix
    notifyListeners();
    await save();
  }

  Future<Directory> _docs() async => documentsDir ?? await getApplicationDocumentsDirectory();

  Future<String> savePhoto(Uint8List bytes, String name) async {
    final dir = Directory('${(await _docs()).path}/field_photos');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final id = newFieldId();
    final ext = name.toLowerCase().endsWith('.png') ? 'png' : 'jpg';
    final rel = 'field_photos/$id.$ext';
    await File('${(await _docs()).path}/$rel').writeAsBytes(bytes, flush: true);
    return rel;
  }

  Future<Uint8List?> readPhoto(String rel) async {
    final f = File('${(await _docs()).path}/$rel');
    return f.existsSync() ? f.readAsBytes() : null;
  }

  // ---------- lookups ----------

  List<FieldProject> get activeProjects => projects.where((p) => p.deletedAt == null).toList()..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  FieldProject? projectOfDay(FieldDay d) {
    for (final p in projects) {
      if (p.days.contains(d)) return p;
    }
    return null;
  }

  ({FieldProject project, FieldDay day})? findSample(String sampleId) {
    for (final p in projects) {
      for (final d in p.days) {
        for (final s in d.samples) {
          if (s.id == sampleId) return (project: p, day: d);
        }
      }
    }
    return null;
  }

  ({FieldProject project, FieldDay day})? findDay(String dayId) {
    for (final p in projects) {
      for (final d in p.days) {
        if (d.id == dayId) return (project: p, day: d);
      }
    }
    return null;
  }

  UwMeasure? measureById(String? id) {
    if (id == null) return null;
    for (final m in measures) {
      if (m.id == id) return m;
    }
    return null;
  }

  SavedMix? mixById(String? id) {
    if (id == null) return null;
    for (final m in mixes) {
      if (m.id == id) return m;
    }
    return null;
  }

  List<FieldDay> daysNewestFirst(FieldProject p) => [...p.days]..sort((a, b) {
        final c = b.date.compareTo(a.date);
        return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
      });

  // ---------- edits ----------

  Future<FieldProject> addProject({required String name, String number = '', String? hubProjectId}) async {
    final p = FieldProject(id: newFieldId(), name: name.trim(), number: number.trim(), hubProjectId: hubProjectId);
    projects.add(p);
    await changed();
    return p;
  }

  /// Finds or makes the project + day for a Master work order.
  Future<FieldDay> addDay(FieldProject p, {required DateTime date, String woNumber = '', String? workOrderId, String contractor = ''}) async {
    final d = FieldDay(id: newFieldId(), date: DateTime(date.year, date.month, date.day), woNumber: woNumber.trim(), workOrderId: workOrderId, contractor: contractor);
    p.days.add(d);
    await changed();
    unawaited(pullHubMixes()); // ADD (1.0.0+20)
    return d;
  }

  /// [copyLoadInfo] false: a fully blank sample (New Sample tile, "Copy load
  /// info?" answered No). True (default): today's carry-over, unchanged.
  Future<FieldSample> addSample(FieldDay d, {bool copyLoadInfo = true}) async {
    final s = FieldSample(id: newFieldId(), number: nextNumber(d)); // 1.0.0+18: across the job + date, highest + 1
    d.lastSampleNumber = s.number;
    // Carry over the things that stay the same all day.
    final prev = !copyLoadInfo || d.samples.isEmpty ? null : (d.samples.toList()..sort((a, b) => b.number.compareTo(a.number))).first;
    if (prev != null) {
      for (final k in stickyInfoKeys) {
        if (prev.info.containsKey(k)) s.info[k] = prev.info[k]!;
      }
      s.specimenSize = prev.specimenSize;
      s.breaks = [...prev.breaks];
      if (prev.info.containsKey('specimens_count')) s.info['specimens_count'] = prev.info['specimens_count']!;
      s.measureId = prev.measureId;
      s.tare = prev.tare;
      s.vom = prev.vom;
      if (prev.mixRefId != null || prev.mix.isNotEmpty) {
        s.mixRefId = prev.mixRefId;
        s.mix = Map.of(prev.mix);
        s.mixNickname = prev.mixNickname;
        s.mixMaterials = [...prev.mixMaterials];
        for (final ph in prev.photos.where((p) => p.kind == 'mix_design')) {
          s.photos.add(FieldPhoto(id: newFieldId(), kind: ph.kind, path: ph.path, name: ph.name));
        }
      }
      // Copied values are not the inspector's entries: an untouched New
      // Sample stays blank and is never sent.
      s.carried = {
        for (final e in s.info.entries) e.key: e.value,
        for (final e in s.mix.entries) 'mix:${e.key}': e.value,
        if (s.photos.isNotEmpty) 'photos': '${s.photos.length}',
      };
    }
    d.samples.add(s);
    await changed();
    autoApplyHubMixes(); // ADD (1.0.0+20)
    final specChanged = autoApplyWoSpecimens(); // ADD (1.0.0+21)
    if (autoMixSamples.contains(s.id) || specChanged) await save();
    return s;
  }

  /// Hub test keys of one sample: the full row (Master) and the Review row.
  static List<String> sampleTestKeys(String sampleId) => [sampleId, 'review-$sampleId'];

  /// Delete Sample (after the confirm dialog): removes it from the phone and
  /// its two hub rows. Offline or signed out, the hub delete waits in the
  /// queue; deleting rows that are already gone is not an error.
  /// Delete Sample, first choice: move it to the day's Recently Deleted.
  /// The phone keeps it. 1.0.0+14: if it reached the hub, its hub rows
  /// (Master and Review) are removed through the offline-safe queue so the hub
  /// never shows two rows with one number; Restore sends it again under its
  /// new number. A queued send is held and re-queued on Restore.
  Future<void> moveSampleToRecentlyDeleted(FieldDay d, FieldSample s) => _serial(() async {
        final inHub = s.sentAt != null || s.hubTouched;
        s.queuedAtDelete = inHub || outbox.any((o) => o.kind == 'sample' && o.id == s.id);
        outbox.removeWhere((o) => o.kind == 'sample' && o.id == s.id);
        d.samples.remove(s);
        s.deletedAt = DateTime.now();
        d.deletedSamples
          ..remove(s)
          ..insert(0, s);
        if (inHub) {
          // Its pictures go with the rows, so Restore uploads them again.
          for (final ph in s.photos) {
            ph.hubPath = '';
            ph.hubHash = '';
          }
          await _removeFromHub(d, s.id);
        }
        // 1.0.0+14 r3: off its pickups first (Restore puts it back), then the
        // day's live samples close up to 1..n.
        await _dropFromPickups(s, keep: true);
        await _compact(d);
        // r4: the delete went through online: the day's resends go now, in
        // number order (not on the 60 s timer).
        await _retryDayNow(d);
        // 1.0.0+18: and those of the job day's other Crete days.
        for (final x in numberGroup(d)) {
          if (!identical(x, d)) await _retryDayNow(x);
        }
        await changed();
      });

  /// 1.0.0+14: the hub rows + pictures of a sample now in Recently Deleted go
  /// through the same offline-safe delete queue as Delete permanently.
  /// r3: returns the error when the delete is queued (null = done). While it
  /// waits, every send from [d] is held (see [dayHeldForDelete]).
  Future<SendError?> _removeFromHub(FieldDay d, String id) async {
    if (!hub.signedIn) {
      _queueDelete(d, id, 'signIn');
      return const SendError(SendFail.signIn);
    }
    try {
      await _deleteSampleFromHub(id);
      _unqueue('delete', id);
      deleteDays.remove(id);
      return null;
    } catch (e) {
      final err = classifyError(e);
      _queueDelete(d, id, err.reason.name);
      return err;
    }
  }

  /// r3: day of each sample whose hub delete is queued (sample id -> day id),
  /// saved, so the day's sends stay held after a restart.
  Map<String, String> deleteDays = {};

  void _queueDelete(FieldDay d, String id, String err) {
    deleteDays[id] = d.id;
    _queue('delete', id, err);
  }

  /// r3: a hub delete for this day is still queued (offline, signed out or
  /// refused): nothing from the day is sent until it goes through, so the hub
  /// never has two rows with one field sample ID.
  /// 1.0.0+18: a delete on any Crete day of the same job day holds them all
  /// (they share one number series).
  bool dayHeldForDelete(FieldDay d) => outbox.any((o) => o.kind == 'delete' && _jobDayIds(d).contains(deleteDays[o.id]));

  /// 1.0.0+18: ids of every Crete day in [d]'s job day.
  Set<String> _jobDayIds(FieldDay d) => {for (final x in numberGroup(d)) x.id};

  /// r3: that hub delete was refused (e.g. 403): shown on the day's banner.
  bool dayDeleteRefused(FieldDay d) => outbox.any((o) => o.kind == 'delete' && _jobDayIds(d).contains(deleteDays[o.id]) && o.lastError == SendFail.refused.name); // 1.0.0+18: job day

  /// r3: what a send from a held day says.
  SendError _heldError(FieldDay d) {
    if (dayDeleteRefused(d)) return const SendError(SendFail.refused, heldForDeleteDetail);
    final o = outbox.firstWhere((o) => o.kind == 'delete' && _jobDayIds(d).contains(deleteDays[o.id])); // 1.0.0+18: job day
    return o.lastError == SendFail.signIn.name ? const SendError(SendFail.signIn) : const SendError(SendFail.offline, heldForDeleteDetail);
  }

  /// r3: pickup lines a deleted sample was on (sample id -> {pickup, line}),
  /// saved, so Restore puts it back on the same pickup.
  Map<String, List<Map<String, dynamic>>> pickupRemoved = {};

  /// r3: takes a deleted sample off every pickup it is on; a pickup already
  /// sent goes again (same row) without it. [keep]: remember the lines for Restore.
  Future<void> _dropFromPickups(FieldSample s, {required bool keep}) async {
    final gone = <Map<String, dynamic>>[];
    for (final pu in _pickupsOf((p) => p.samples.any((ps) => ps.testId == s.id))) {
      for (final ps in pu.samples.where((ps) => ps.testId == s.id)) {
        gone.add({'pickup': pu.id, 'line': ps.toJson()});
      }
      pu.samples.removeWhere((ps) => ps.testId == s.id);
      await _pickupChanged(pu, 'sampleremoved');
    }
    if (keep && gone.isNotEmpty) {
      pickupRemoved[s.id] = [...?pickupRemoved[s.id], ...gone];
    } else if (!keep) {
      pickupRemoved.remove(s.id);
    }
  }

  /// r3: Restore puts the sample back on the pickups it was on.
  Future<void> _backOnPickups(FieldDay d, FieldSample s) async {
    final lines = pickupRemoved.remove(s.id) ?? const <Map<String, dynamic>>[];
    for (final e in lines) {
      for (final pu in _pickupsOf((p) => p.id == e['pickup'])) {
        if (pu.samples.any((ps) => ps.testId == s.id)) continue;
        pu.samples.add(pk.Sample.fromJson(Map<String, dynamic>.from(e['line'] as Map))..setId = effectiveInfo(s, 'field_sample_id', day: d));
        await _pickupChanged(pu, 'restored');
      }
    }
  }

  /// r3: lines in sample-number order (so the email lines follow the field
  /// IDs), saved, and sent again if the pickup was already sent.
  Future<void> _pickupChanged(pk.Pickup pu, String why) async {
    _sortPickup(pu);
    if (pickupHooks.store?.pickups.contains(pu) ?? false) await pickupHooks.store!.updatePickup(pu);
    if (sentPickups.contains(pu.id) || outbox.any((o) => o.kind == 'pickup' && o.id == pu.id)) {
      _jobFor(pu);
      _queue('pickup', pu.id, why);
    }
  }

  /// r3: a pickup's lines by their sample's number; lines with no sample on
  /// the phone keep their order after them.
  void _sortPickup(pk.Pickup pu) {
    int key(pk.Sample ps) {
      if (ps.testId.isEmpty) return 1 << 30;
      final loc = findSample(ps.testId);
      if (loc == null) return 1 << 30;
      return loc.day.samples.firstWhere((x) => x.id == ps.testId).number;
    }
    final idx = {for (var i = 0; i < pu.samples.length; i++) pu.samples[i]: i};
    pu.samples.sort((a, b) {
      final c = key(a).compareTo(key(b));
      return c != 0 ? c : idx[a]!.compareTo(idx[b]!);
    });
  }

  /// 1.0.0+18 (Chris, Dec 16 9:46 AM): the Crete days of one project on the
  /// same date are one job day for numbering: their samples count across
  /// all of them (1, 2 on the first, then 3, 4 on the second). [d] included.
  List<FieldDay> numberGroup(FieldDay d) {
    final p = projectOfDay(d);
    final g = <FieldDay>[
      for (final x in p?.days ?? const <FieldDay>[])
        if (isoDay(x.date) == isoDay(d.date)) x,
    ];
    if (!g.contains(d)) g.add(d);
    return g;
  }

  /// 1.0.0+18 (Chris, Dec 16 9:48 AM): a new sample's number is the highest
  /// number on the job day (every day in [numberGroup]) + 1.
  int nextNumber(FieldDay d) {
    var hi = 0;
    for (final x in numberGroup(d)) {
      for (final s in x.samples) {
        if (s.number > hi) hi = s.number;
        // 1.0.0+18 r2 (BeeBoop, C): a typed Field sample ID counts with the
        // digits after a trailing "-C"; no such digits = no number.
        final t = _typedCNumber(s);
        if (t != null && t > hi) hi = t;
      }
    }
    return hi + 1;
  }

  /// 1.0.0+18 r2: the Field sample ID the inspector typed, or null.
  String? _typedId(FieldSample s) {
    if (!s.info.containsKey('field_sample_id')) return null;
    final v = s.info['field_sample_id']!.trim();
    return v.isEmpty ? null : v;
  }

  /// 1.0.0+18 r2: the number after a trailing "-C" in a typed Field sample ID.
  int? _typedCNumber(FieldSample s) {
    final v = _typedId(s);
    if (v == null) return null;
    final m = RegExp(r'-C(\d+)$').firstMatch(v);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// 1.0.0+18: lowest open number across the job day, not counting [skip].
  int _lowestOpenInGroup(FieldDay d, {FieldSample? skip}) {
    final used = <int>{
      for (final x in numberGroup(d))
        for (final s in x.samples)
          if (!identical(s, skip)) s.number,
    };
    var n = 1;
    while (used.contains(n)) {
      n++;
    }
    return n;
  }

  /// 1.0.0+14: after any delete on a day the live samples are 1..n in their
  /// current order (old gaps closed too). One already in Master (or on a
  /// pickup) is sent again to its same rows with the new number. The next New
  /// Sample is the highest number + 1. 1.0.0+18: across every day of the job
  /// day ([numberGroup]), in number order (then day order).
  Future<void> _compact(FieldDay d) async {
    final group = numberGroup(d);
    final order = [
      for (final x in group)
        for (final s in x.samples) (x, s),
    ];
    final at = {for (var i = 0; i < order.length; i++) order[i].$2: i};
    order.sort((a, b) {
      final c = a.$2.number.compareTo(b.$2.number);
      return c != 0 ? c : at[a.$2]!.compareTo(at[b.$2]!);
    });
    // 1.0.0+18 r2 (BeeBoop, C): a sample with a typed Field sample ID keeps
    // its number exactly; the others close up into 1, 2, 3... skipping the
    // numbers the typed ones hold.
    final held = <int>{for (final e in order) if (_typedId(e.$2) != null) e.$2.number};
    var next = 1;
    for (var i = 0; i < order.length; i++) {
      final (day, x) = order[i];
      if (_typedId(x) != null) continue;
      while (held.contains(next)) {
        next++;
      }
      if (x.number != next) {
        x.number = next;
        await _renumbered(day, x);
      }
      next++;
    }
    for (final x in group) {
      x.samples.sort((a, b) => a.number.compareTo(b.number));
      x.lastSampleNumber = x.samples.isEmpty ? 0 : x.samples.last.number;
    }
    if (group.length == 1) d.lastSampleNumber = order.length;
  }

  /// 1.0.0+14: [x] got a new number. Its Master + Review rows are sent again
  /// (same test keys) and any pickup it is on shows the new field sample ID;
  /// a pickup already sent is sent again to its same row.
  Future<void> _renumbered(FieldDay d, FieldSample x) async {
    if (x.sentHash != null || x.sentAt != null || x.hubTouched) _queue('sample', x.id, 'renumbered');
    final setId = effectiveInfo(x, 'field_sample_id', day: d);
    for (final pu in _pickupsOf((p) => p.samples.any((ps) => ps.testId == x.id))) {
      for (final ps in pu.samples) {
        if (ps.testId == x.id) ps.setId = setId;
      }
      await _pickupChanged(pu, 'renumbered');
    }
  }

  /// 1.0.0+14: pickups (saved or waiting to send) that match [test], each once.
  List<pk.Pickup> _pickupsOf(bool Function(pk.Pickup) test) {
    final out = <String, pk.Pickup>{};
    for (final p in pickupHooks.store?.pickups ?? const <pk.Pickup>[]) {
      if (!p.isDeleted && test(p)) out[p.id] = p;
    }
    for (final j in pickupJobs.values) {
      if (!j.$1.isDeleted && test(j.$1)) out.putIfAbsent(j.$1.id, () => j.$1);
    }
    return out.values.toList();
  }

  /// 1.0.0+14: makes sure a pickup queued from here can be found by the retry.
  void _jobFor(pk.Pickup pu) {
    if (pickupJobs.containsKey(pu.id)) return;
    for (final pr in pickupHooks.store?.projects ?? const <pk.Project>[]) {
      if (pr.id == pu.projectId) {
        pickupJobs[pu.id] = (pu, pr);
        return;
      }
    }
  }

  /// r4: [d] has a queued sample send (other than [except]).
  bool _dayHasQueuedSamples(FieldDay d, {FieldSample? except}) {
    final ids = {for (final s in d.samples) if (s != except) s.id};
    return outbox.any((o) => o.kind == 'sample' && ids.contains(o.id));
  }

  /// r4: sends [d]'s queued samples (plus [also]) to the hub in ascending
  /// current sample number, never queue order, so every field sample ID is
  /// moved off its old row before another sample takes it. When one that
  /// already has hub rows does not go (failed, or a refused one still waiting
  /// [dueAt]), its rows may still carry an older number, so every higher
  /// number of the day waits in the queue: no hub write ever makes two rows
  /// share one field sample ID. One with no hub rows yet never holds the rest.
  Future<(int, SendError?)> _sendInOrder(FieldProject p, FieldDay d, {List<FieldSample> also = const [], DateTime? dueAt}) async {
    final queued = {for (final o in outbox) if (o.kind == 'sample') o.id};
    final todo = [for (final x in d.samples) if (queued.contains(x.id) || also.contains(x)) x]..sort((a, b) => a.number.compareTo(b.number));
    var sent = 0;
    var hold = false;
    SendError? err;
    for (final x in todo) {
      final hadRows = x.sentAt != null || x.hubTouched;
      if (!hold && dueAt != null) {
        final o = outbox.where((o) => o.kind == 'sample' && o.id == x.id).firstOrNull;
        if (o != null && !o.dueAt(dueAt)) {
          if (hadRows) hold = true;
          continue;
        }
      }
      if (hold) {
        if (!outbox.any((o) => o.kind == 'sample' && o.id == x.id)) {
          _queue('sample', x.id, err != null && (err.reason == SendFail.offline || err.reason == SendFail.signIn) ? err.reason.name : 'retry');
        }
        continue;
      }
      try {
        await _sendSampleNow(p, d, x);
        _unqueue('sample', x.id);
        sent++;
      } catch (e) {
        final e2 = classifyError(e);
        if (err == null || e2.reason == SendFail.offline) err = e2;
        _queue('sample', x.id, e2.reason.name);
        if (e2.reason == SendFail.refused && dueAt != null) {
          for (final o in outbox.where((o) => o.kind == 'sample' && o.id == x.id)) {
            o.lastAttemptAt = dueAt;
          }
        }
        if (hadRows || e2.reason == SendFail.offline || e2.reason == SendFail.signIn) hold = true;
      }
    }
    return (sent, err);
  }

  /// r4: right after a delete (online), the day's queued items go: samples
  /// in number order first, then its pickups and day notes. Nothing goes while
  /// the day is held (a hub delete still queued) or waiting on its project.
  Future<void> _retryDayNow(FieldDay d) async {
    final p = projectOfDay(d);
    if (p == null || !hub.signedIn || dayHeldForDelete(d)) return; // 1.0.0+18: Waiting on project no longer holds
    if (!outbox.any((o) => _dayOfItem(o) == d)) return;
    final (_, err) = await _sendInOrder(p, d);
    if (err != null) return;
    for (final o in [...outbox]) {
      if (!outbox.contains(o) || (o.kind != 'pickup' && o.kind != 'daynotes') || _dayOfItem(o) != d) continue;
      try {
        if (o.kind == 'daynotes') {
          await _sendDayNotesNow(p, d);
        } else {
          final job = pickupJobs[o.id] ?? pickupLookup?.call(o.id);
          if (job == null) continue;
          await _sendPickupNow(job.$1, job.$2);
        }
        _unqueue(o.kind, o.id);
      } catch (e) {
        final e2 = classifyError(e);
        _queue(o.kind, o.id, e2.reason.name);
        if (e2.reason == SendFail.offline) return;
      }
    }
  }

  /// Recently Deleted → Restore. 1.0.0+14: the restored sample takes the
  /// lowest open number on the day; nothing else moves.
  Future<void> restoreSample(FieldDay d, FieldSample s) => _serial(() async {
        d.deletedSamples.remove(s);
        s.deletedAt = null;
        // r4: its hub delete may still be waiting. It always stays first in
        // line (its hub rows may still carry an older number than the phone
        // shows), and the sample is sent again after it, with the day's other
        // sends in number order, so the hub never has two rows with one field
        // sample ID at any moment.
        final n = _lowestOpenInGroup(d, skip: s); // 1.0.0+18: across the job day
        if (!d.samples.contains(s)) d.samples.add(s);
        if (n != s.number) {
          s.number = n;
          // Already in Master under the old number: send again (same rows).
          await _renumbered(d, s);
        }
        if (s.number > d.lastSampleNumber) d.lastSampleNumber = s.number;
        d.samples.sort((a, b) => a.number.compareTo(b.number));
        if (s.queuedAtDelete) _queue('sample', s.id, 'restored');
        s.queuedAtDelete = false;
        // r3: back on the pickup it was on.
        await _backOnPickups(d, s);
        await changed();
      });

  /// Delete permanently (from the Delete Sample choice or Recently Deleted).
  /// Removes it from the phone and, if it ever reached the hub, its full and
  /// Review rows too, through the offline-safe queue.
  Future<SendOutcome> deleteSample(FieldDay d, FieldSample s) => _deleteSample(d, s);

  /// [closeGap] false: the whole day is going (nothing left to renumber).
  Future<SendOutcome> _deleteSample(FieldDay d, FieldSample s, {bool closeGap = true}) => _serial(() async {
        final wasQueued = s.queuedAtDelete || s.hubTouched || outbox.any((o) => o.kind == 'sample' && o.id == s.id);
        d.samples.remove(s);
        d.deletedSamples.remove(s);
        outbox.removeWhere((o) => o.kind == 'sample' && o.id == s.id);
        // r3: the hub delete goes (or is queued) BEFORE the day is renumbered,
        // so it is always ahead of the resends; then off its pickups; then the
        // day's live samples close up to 1..n.
        var out = const SendOutcome();
        if (s.sentAt != null || wasQueued) {
          final err = await _removeFromHub(d, s.id);
          out = err == null ? const SendOutcome(sent: 1) : SendOutcome(queued: 1, error: err);
        }
        await _dropFromPickups(s, keep: false);
        if (closeGap) await _compact(d);
        // r4: the delete went through online: the day's resends go now, in
        // number order (not on the 60 s timer).
        if (closeGap) await _retryDayNow(d);
        // 1.0.0+18: and those of the job day's other Crete days.
        if (closeGap) {
          for (final x in numberGroup(d)) {
            if (!identical(x, d)) await _retryDayNow(x);
          }
        }
        await changed();
        return out;
      });

  // ---------- day edit / delete ----------

  /// Edit a day's date and work order (Day screen). Anything already in
  /// Master is sent again (same rows, never a second copy) so Master gets the
  /// fixed date / WO. The day's Master work order link is always kept
  /// (1.0.0+13).
  Future<void> editDay(FieldDay d, {required DateTime date, required String woNumber}) => _serial(() async {
        final newDate = DateTime(date.year, date.month, date.day);
        final wo = normalizeWo(woNumber);
        final dateChanged = isoDay(newDate) != isoDay(d.date);
        // Compare the tidied forms on both sides, so a stored "W01-" or
        // lowercase number is not taken as a change (r3).
        final woChanged = wo != normalizeWo(d.woNumber);
        if (!dateChanged && !woChanged) return;
        d.date = newDate;
        // The stored number is rewritten only when the WO really changed.
        // 1.0.0+13: the Master link is kept when a real WO is typed; the
        // send goes to the linked record and the WO is written onto it.
        if (woChanged) d.woNumber = wo;
        for (final s in d.samples) {
          if (s.sentHash != null || s.hubTouched) _queue('sample', s.id, 'edited');
        }
        if (d.notesSentHash != null) _queue('daynotes', d.id, 'edited');
        await changed();
      });

  /// 1.0.0+13: the day's project has no number yet (Waiting on project).
  bool dayWaitingOnProject(FieldDay d) {
    final p = projectOfDay(d);
    return p != null && waitingOnProject(p, d);
  }

  /// 1.0.0+13: the project number of a Waiting-on-project day, typed in the
  /// day's Project box or taken from Pick from Master (then the day is also
  /// linked to that work order). Queued sends go on the next retry.
  Future<void> enterProjectNumber(FieldProject p, FieldDay d, {required String number, String? hubProjectId, String? workOrderId, String woNumber = '', String contractor = ''}) => _serial(() async {
        final n = number.trim();
        if (n.isEmpty) return;
        p.number = n;
        if ((p.hubProjectId ?? '').isEmpty) p.hubProjectId = hubProjectId;
        if (workOrderId != null && workOrderId.isNotEmpty && (d.workOrderId ?? '').isEmpty) {
          d.workOrderId = workOrderId;
          if (!isValidWo(d.woNumber) && isValidWo(woNumber)) d.woNumber = normalizeWo(woNumber);
          if (d.contractor.isEmpty) d.contractor = contractor;
          // 1.0.0+18: the day's items already went with no Master record (no
          // longer held); they go again, same rows, now on this record.
          for (final s in d.samples) {
            if (s.sentHash != null || s.hubTouched) _queue('sample', s.id, 'edited');
          }
          if (d.notesSentHash != null) _queue('daynotes', d.id, 'edited');
        }
        // 1.0.0+14: a pickup sent before the link goes again with it.
        _relinkPickups(d);
        await changed();
        unawaited(pullHubMixes()); // ADD (1.0.0+20)
      });

  /// A Pending day's work order arrived in Master: link the day to it, the
  /// same as Pick from Master. Only a real WO number goes in the WO field.
  /// Anything already in Master is sent again so it lands on that WO.
  Future<void> fillDayFromMaster(FieldProject p, FieldDay d, {required String workOrderId, required String woNumber, String? hubProjectId, String contractor = ''}) => _serial(() async {
        // Re-check right before writing: a real WO typed meanwhile counts too.
        if (d.workOrderId != null || isValidWo(d.woNumber)) return;
        d.workOrderId = workOrderId;
        if (isValidWo(woNumber)) d.woNumber = normalizeWo(woNumber);
        if (d.contractor.isEmpty) d.contractor = contractor;
        p.hubProjectId ??= hubProjectId;
        for (final s in d.samples) {
          if (s.sentHash != null || s.hubTouched) _queue('sample', s.id, 'edited');
        }
        if (d.notesSentHash != null) _queue('daynotes', d.id, 'edited');
        // 1.0.0+14: a pickup sent before the link goes again with it.
        _relinkPickups(d);
        await changed();
        unawaited(pullHubMixes()); // ADD (1.0.0+20)
      });

  /// Long-press a day, first choice: move it to the project's Recently
  /// Deleted. The phone keeps it and Master keeps what was sent; anything
  /// waiting to send is held and queued again on Restore.
  Future<void> moveDayToRecentlyDeleted(FieldProject p, FieldDay d) => _serial(() async {
        for (final s in d.samples) {
          if (outbox.any((o) => o.kind == 'sample' && o.id == s.id)) s.queuedAtDelete = true;
          outbox.removeWhere((o) => o.kind == 'sample' && o.id == s.id);
        }
        d.notesQueuedAtDelete = outbox.any((o) => o.kind == 'daynotes' && o.id == d.id);
        outbox.removeWhere((o) => o.kind == 'daynotes' && o.id == d.id);
        p.days.remove(d);
        d.deletedAt = DateTime.now();
        p.deletedDays
          ..remove(d)
          ..insert(0, d);
        await changed();
      });

  /// 1.0.0+18 r2 (BeeBoop): a restored day never repeats a number on its job
  /// day: its samples go after the highest existing number of the job day's
  /// other Crete days, in their number order. Already above it: nothing
  /// moves. A typed Field sample ID keeps its number and its ID.
  Future<void> _placeRestoredDay(FieldDay d) async {
    final others = [
      for (final x in numberGroup(d))
        if (!identical(x, d))
          for (final s in x.samples) s,
    ];
    var hi = 0;
    for (final s in others) {
      if (s.number > hi) hi = s.number;
      final t = _typedCNumber(s);
      if (t != null && t > hi) hi = t;
    }
    if (!d.samples.any((s) => _typedId(s) == null && s.number <= hi)) return;
    // A typed Field sample ID keeps its number exactly (C); the rest follow
    // the highest number in their own order.
    final order = [
      for (final s in [...d.samples]..sort((a, b) => a.number.compareTo(b.number)))
        if (_typedId(s) == null) s,
    ];
    for (var i = 0; i < order.length; i++) {
      final s = order[i];
      if (s.number == hi + 1 + i) continue;
      s.number = hi + 1 + i;
      await _renumbered(d, s);
    }
    d.samples.sort((a, b) => a.number.compareTo(b.number));
    if (d.samples.isNotEmpty) d.lastSampleNumber = d.samples.last.number;
  }

  /// Recently Deleted → Restore a day.
  Future<void> restoreDay(FieldProject p, FieldDay d) => _serial(() async {
        p.deletedDays.remove(d);
        d.deletedAt = null;
        if (!p.days.contains(d)) p.days.add(d);
        await _placeRestoredDay(d); // 1.0.0+18 r2
        for (final s in d.samples) {
          if (s.queuedAtDelete) _queue('sample', s.id, 'restored');
          s.queuedAtDelete = false;
        }
        if (d.notesQueuedAtDelete) _queue('daynotes', d.id, 'restored');
        d.notesQueuedAtDelete = false;
        await changed();
      });

  /// Delete a day permanently: every sample on it goes the same way as Delete
  /// permanently on a sample (removed from Master and Review too, through the
  /// offline-safe queue), and so do the day's notes in Master.
  Future<SendOutcome> deleteDayPermanently(FieldProject p, FieldDay d) async {
    var queued = 0;
    SendError? err;
    for (final s in [...d.samples, ...d.deletedSamples]) {
      final r = await _deleteSample(d, s, closeGap: false);
      queued += r.queued;
      err ??= r.error;
    }
    return _serial(() async {
      p.days.remove(d);
      p.deletedDays.remove(d);
      outbox.removeWhere((o) => o.kind == 'daynotes' && o.id == d.id);
      if (d.notesSentHash == null) {
        await changed();
        return SendOutcome(queued: queued, error: err);
      }
      if (!hub.signedIn) {
        _queue('notesdelete', d.id, 'signIn');
        await changed();
        return SendOutcome(queued: queued + 1, error: err ?? const SendError(SendFail.signIn));
      }
      try {
        await hub.deleteRows(['daynotes-${d.id}']);
        await changed();
        return SendOutcome(queued: queued, error: err);
      } catch (e) {
        final e2 = classifyError(e);
        _queue('notesdelete', d.id, e2.reason.name);
        await changed();
        return SendOutcome(queued: queued + 1, error: err ?? e2);
      }
    });
  }

  /// A deleted sample's hub rows (full + Review) and its uploaded pictures.
  Future<void> _deleteSampleFromHub(String sampleId) async {
    await hub.deleteRows(sampleTestKeys(sampleId));
    await hub.deleteSampleFiles(sampleId);
  }

  /// A pickup deleted permanently (Pickup's Recently Deleted or Delete
  /// permanently): its hub pickup_request row goes too, through the queue.
  /// Moving it to Recently Deleted leaves the hub alone.
  Future<SendOutcome> deletePickupFromHub(String pickupId) => _serial(() async {
        pickupJobs.remove(pickupId);
        sentPickups.remove(pickupId);
        _unqueue('pickup', pickupId);
        // Always cleared in the hub (a row that isn't there is fine): a pickup
        // can be saved to the hub without being marked sent.
        if (!hub.signedIn) {
          _queue('pickupdelete', pickupId, 'signIn');
          await changed();
          return const SendOutcome(queued: 1, error: SendError(SendFail.signIn));
        }
        try {
          await _deletePickupRows(pickupId);
          _unqueue('pickupdelete', pickupId);
          await changed();
          return const SendOutcome(sent: 1);
        } catch (e) {
          final err = classifyError(e);
          _queue('pickupdelete', pickupId, err.reason.name);
          await changed();
          return SendOutcome(queued: 1, error: err);
        }
      });

  void applyMixToSample(FieldSample s, SavedMix m) {
    s.mixRefId = m.id;
    s.mix = Map.of(m.fields);
    s.mixNickname = m.nickname;
    s.mixMaterials = [...m.materials];
    s.photos.removeWhere((p) => p.kind == 'mix_design');
    if (m.photoPath.isNotEmpty) {
      s.photos.add(FieldPhoto(id: newFieldId(), kind: 'mix_design', path: m.photoPath, name: m.sourceFile.isEmpty ? 'mix_design.jpg' : m.sourceFile));
    }
  }

  /// Items the hub could not take because the day's work order is not in
  /// Master. They stay queued (never dropped) and the day shows it.
  bool needsWorkOrder(String kind, String id) => outbox.any((o) => o.kind == kind && o.id == id && o.lastError == SendFail.noWorkOrder.name);

  // ---------- timeline (Bluetooth remote / tap) ----------

  /// Stamps the next truck time now. Returns what was stamped.
  TruckTime? stampNext(FieldSample s, {DateTime? at}) {
    final t = s.nextTruckTime;
    if (t == null) return null;
    s.times[t] = at ?? DateTime.now();
    notifyListeners();
    unawaited(save());
    return t;
  }

  // ---------- sending ----------

  bool _sending = false;
  Future<void>? _running;

  /// One hub job at a time, so two sends of one sample can never race into
  /// two rows.
  Future<T> _serial<T>(Future<T> Function() job) async {
    while (_running != null) {
      try {
        await _running;
      } catch (_) {}
    }
    final c = Completer<void>();
    _running = c.future;
    try {
      return await job();
    } finally {
      _running = null;
      c.complete();
    }
  }

  bool get sending => _sending;

  void _queue(String kind, String id, String err) {
    final existing = outbox.where((o) => o.kind == kind && o.id == id);
    final OutboxItem o;
    if (existing.isEmpty) {
      o = OutboxItem(kind: kind, id: id);
      outbox.add(o);
    } else {
      o = existing.first;
    }
    o.lastError = err;
    if (err == SendFail.refused.name) {
      o.attempts++;
      o.lastAttemptAt = DateTime.now();
    } else {
      o.attempts = 0;
      o.lastAttemptAt = null;
    }
  }

  /// The hub refused this item (4xx); it is kept and retried later.
  bool needsAttention(String kind, String id) => outbox.any((o) => o.kind == kind && o.id == id && o.lastError == SendFail.refused.name);

  void _unqueue(String kind, String id) {
    outbox.removeWhere((o) => o.kind == kind && o.id == id);
    // 1.0.0+16: sent without a Master record although a real WO is typed:
    // kept in the queue (no badge, shows Sent) so a retry links it as soon
    // as Master has that WO.
    if (_awaitingLink.remove('$kind:$id')) _queue(kind, id, awaitingWoDetail);
    if (_holdsFileOf(kind, id)) _queue(kind, id, heldFileDetail); // 1.0.0+18 r5 R5-1: held file keeps it pending
  }

  /// 1.0.0+16: 'kind:id' of items that just went to the hub with no Master
  /// record while the day names a real WO (Chris, Dec 15: a missing WO never
  /// holds a send; once it is filled in it goes everywhere needed).
  final Set<String> _awaitingLink = {};

  void _noteLink(HubTarget t, FieldDay d, String kind, String id) {
    if (t.workOrderId == null && isValidWo(d.woNumber)) {
      _awaitingLink.add('$kind:$id');
    } else {
      _awaitingLink.remove('$kind:$id');
    }
  }

  /// 1.0.0+16: an item waiting for its WO to show up in Master goes again
  /// only once the day is linked or Master has the day's WO (a lookup only,
  /// the same cost as the old held retry). Otherwise it stays queued.
  Future<bool> _linkReady(OutboxItem o) async {
    if (o.kind == 'pickup') return _pickupLinkReady(o); // 1.0.0+18
    final d = _dayOfItem(o);
    if (d == null || d.workOrderId != null || !isValidWo(d.woNumber)) return true;
    final t = await hub.resolve(woNumber: d.woNumber);
    return t.workOrderId != null;
  }

  /// 1.0.0+18: a pickup sent with no Master record while it names a real WO
  /// goes again only once Master has one of the WOs it would be sent under
  /// (a lookup only). Otherwise it stays quietly queued.
  Future<bool> _pickupLinkReady(OutboxItem o) async {
    final job = pickupJobs[o.id] ?? pickupLookup?.call(o.id);
    if (job == null) return true;
    final pickup = job.$1;
    final day = pickup.dayId.isEmpty ? null : _dayById(pickup.dayId);
    if (day != null && (day.workOrderId ?? '').isNotEmpty) return true;
    final named = <String>[
      if (day == null)
        pickup.workOrder
      else if (isValidWo(day.woNumber))
        day.woNumber
      else
        for (final g in _pickupWoGroups(pickup, day)) g.$1,
    ].where(isValidWo).toList();
    if (named.isEmpty) return true;
    for (final w in named) {
      if ((await hub.resolve(woNumber: w, requireWorkOrder: false)).workOrderId != null) return true;
    }
    return false;
  }

  Future<void> _sendSampleNow(FieldProject p, FieldDay d, FieldSample s) async {
    final target = await hub.resolve(workOrderId: d.workOrderId, woNumber: d.woNumber);
    if (target.workOrderId != null) d.workOrderId = target.workOrderId;
    if (target.projectId != null) p.hubProjectId = target.projectId;
    // From here on something may land in the hub even if the send fails
    // part way, so a permanent delete must clean up the hub too.
    s.hubTouched = true;
    final measure = measureById(s.measureId);
    final paths = <String, String>{};
    // 1.0.0+18 r2 (Chris, Dec 16: "leave nothing"): pictures go now. No
    // Master record = the hub unfiled folder; the resend after the link
    // moves them into the project folder (same row).
    final photosNow = s.photos;
    final liveHeld = <String>{}; // 1.0.0+18 r6 R6-1
    for (final ph in photosNow) {
      final bytes = await readPhoto(ph.path);
      if (bytes == null) continue;
      liveHeld.add('sample|${s.id}|${ph.id}|'); // 1.0.0+18 r6 R6-1
      final bytesHash = contentHashOf(base64Encode(bytes));
      final relink = target.projectId != null && isUnfiledPath(ph.hubPath); // 1.0.0+18 r2
      if (ph.hubPath.isNotEmpty && ph.hubHash == bytesHash && !relink) {
        // Same picture already in the hub: don't upload it again.
        paths[ph.kind] = ph.hubPath;
        refusedFiles.removeWhere((k) => k.startsWith('sample|${s.id}|${ph.id}|')); // 1.0.0+18 r5 R5-1
        continue;
      }
      final ext = ph.path.endsWith('.png') ? 'png' : 'jpg';
      // 1.0.0+18 r5 R5-1 (one rule for refused files): a picture the hub
      // refused is held, never skipped: every later send writes it again at
      // the current path; the rows still go without it meanwhile.
      final heldFile = 'sample|${s.id}|${ph.id}|';
      final refusedKey = '$heldFile$bytesHash';
      final held = refusedFiles.any((k) => k.startsWith(heldFile)); // 1.0.0+18 r5 R5-2
      final String placed;
      try {
        placed = await _placeFile( // 1.0.0+18 r2: was hub.uploadFile
          target,
          'crete-pro-${isoDay(d.date)}-${s.id}-${ph.kind}.$ext',
          HubFile(name: ph.name, bytes: bytes, mime: ext == 'png' ? 'image/png' : 'image/jpeg', note: 'MERK Crete Pro ${ph.kind.replaceAll('_', ' ')} · ${s.name}'),
          unfiledPath: relink ? ph.hubPath : '',
          sameBytes: relink && ph.hubHash == bytesHash && !held, // 1.0.0+18 r5 R5-2: a held relink writes file + row again
        );
      } catch (e) {
        // 1.0.0+18 r3 F4: no signal / signed out still stops the send (it is
        // retried); a file the hub refuses never holds the sample.
        final err = classifyError(e);
        if (err.reason == SendFail.offline || err.reason == SendFail.signIn) rethrow;
        _fileNotFiled(heldFile, refusedKey, ph.name, err);
        continue;
      }
      refusedFiles.removeWhere((k) => k.startsWith(heldFile)); // 1.0.0+18 r5 R5-1: filed, no longer held
      paths[ph.kind] = placed;
      ph.hubPath = paths[ph.kind]!;
      ph.hubHash = bytesHash;
    }
    // 1.0.0+18 r6 R6-1: a held picture whose phone copy is gone (removed from
    // the sample, or its file unreadable) is dropped, so the sample stops
    // being re-sent. Reached only when the loop finished (no offline/signIn).
    refusedFiles.removeWhere((k) => k.startsWith('sample|${s.id}|') && !liveHeld.any(k.startsWith));
    await _mergeHubBeforeSend(d, s); // ADD (1.0.0+19): pull Master Pocket Mode edits first
    final hash = s.contentHash();
    final sampleId = sendFieldSampleId(d, s);
    await hub.upsert(
      target,
      HubRecord(
        recordType: 'concrete_sample',
        testKey: s.id,
        sampleId: sampleId.isEmpty ? null : sampleId,
        testDate: isoDay(d.date),
        details: sampleHubDetails(project: p, day: d, s: s, measure: measure, photoPaths: paths),
      ),
    );
    await hub.upsert(
      target,
      HubRecord(
        recordType: 'concrete_sample_review',
        testKey: 'review-${s.id}',
        sampleId: sampleId.isEmpty ? null : sampleId,
        testDate: isoDay(d.date),
        details: {...sampleReviewDetails(project: p, day: d, s: s, measure: measure), 'source_test_key': s.id},
      ),
    );
    s.sentAt = DateTime.now();
    s.sentHash = hash;
    _noteHubBaseAfterSend(s); // ADD (1.0.0+19)
    // 1.0.0+14: the day's samples went to a Master record: a pickup from this
    // day sent without that link goes again (same row) to carry it.
    _relinkPickups(d);
    _noteLink(target, d, 'sample', s.id);
  }

  /// 1.0.0+14: Master record id each pickup row was last sent with ('' =
  /// none), so a pickup from a day linked later is sent again with the link.
  Map<String, String> pickupLinks = {};

  /// 1.0.0+18 r2: pickup files sent with no project, by file name -> their
  /// hub unfiled path, so the send after the link moves them (same row).
  Map<String, String> unfiledFiles = {};

  /// 1.0.0+18 r2 (hub unfiled folder, RELINK_DESIGN 3.3): puts one file on
  /// the hub. With a project, a copy sent earlier with none ([unfiledPath]) is
  /// moved into the project folder first and its same row updated; then the
  /// current bytes go to that path unless [sameBytes] (the moved file is
  /// already them). Returns the hub path.
  Future<String> _placeFile(HubTarget target, String name, HubFile file, {String unfiledPath = '', bool sameBytes = false}) async {
    final Object h = hub;
    if (target.projectId != null && unfiledPath.isNotEmpty && isUnfiledPath(unfiledPath) && h is HubFileRelink) {
      final moved = await h.relinkFile(target, unfiledPath);
      if (moved != null) return sameBytes ? moved : h.uploadAt(target, moved, file);
    }
    return hub.uploadFile(target, name, file);
  }

  /// 1.0.0+18 r3 F4 / r5 R5-1: files the hub refused and still held, by key
  /// (kind|item|file|bytes). Each is logged once and written again on every
  /// later send until the file and its row both go; the phone keeps its copy.
  Set<String> refusedFiles = {};

  /// 1.0.0+18 r5 R5-1: queue detail of a sample or pickup that went out
  /// with a refused file still held: kept quietly in the queue (no badge,
  /// shows Sent) so every later send writes that file again.
  static const heldFileDetail = 'heldFile';

  /// 1.0.0+18 r5 R5-1: the sample or pickup [id] (still on the phone) has a
  /// refused file still held.
  bool _holdsFileOf(String kind, String id) {
    if (kind == 'sample') return findSample(id) != null && refusedFiles.any((k) => k.startsWith('sample|$id|'));
    if (kind == 'pickup') return (pickupJobs[id] ?? pickupLookup?.call(id)) != null && refusedFiles.any((k) => k.startsWith('pickup|crete-pro-pickup-$id-'));
    return false;
  }

  /// 1.0.0+18 r3 F4 / r5 R5-1: logs a file the hub refused, once, and holds
  /// it for the next send ([file] = its key without the bytes). Nothing is
  /// deleted from the phone.
  void _fileNotFiled(String file, String key, String name, SendError err) {
    refusedFiles.removeWhere((k) => k.startsWith(file) && k != key);
    if (!refusedFiles.add(key)) return;
    debugPrint('Crete Pro file not filed (${err.reason.name}), held for the next send: $name ${err.detail}');
  }

  /// 1.0.0+14: queues every sent pickup from [d] whose hub row does not carry
  /// the day's Master record yet. The typed WO is not needed for this.
  void _relinkPickups(FieldDay d) {
    final link = d.workOrderId ?? '';
    if (link.isEmpty) return;
    for (final pu in _pickupsOf((p) => p.dayId == d.id)) {
      if (!sentPickups.contains(pu.id) || pickupLinks[pu.id] == link) continue;
      _jobFor(pu);
      _queue('pickup', pu.id, 'linked');
    }
  }

  Future<void> _sendDayNotesNow(FieldProject p, FieldDay d) async {
    final target = await hub.resolve(workOrderId: d.workOrderId, woNumber: d.woNumber);
    final hash = notesHash(d.notes);
    await hub.upsert(
      target,
      HubRecord(
        recordType: 'field_day_notes',
        testKey: 'daynotes-${d.id}',
        testDate: isoDay(d.date),
        details: {
          'schema': 'merk_crete_pro_day_notes_v1',
          'project': {'name': p.name, 'number': p.number},
          'work_order_number': isValidWo(d.woNumber) ? normalizeWo(d.woNumber) : '',
          'work_date': isoDay(d.date),
          'notes': d.notes,
        },
      ),
    );
    d.notesSentHash = hash;
    _noteLink(target, d, 'daynotes', d.id);
  }

  /// Stable content hash of the notes (FNV, same as samples).
  static String notesHash(String notes) => contentHashOf(notes);

  bool dayNotesNeedSend(FieldDay d) => d.notes.trim().isNotEmpty && d.notesSentHash != notesHash(d.notes);

  /// Send to Master from the Sample page.
  Future<SendOutcome> sendSample(FieldSample s) => _serial(() async {
        final loc = findSample(s.id);
        if (loc == null) return const SendOutcome(error: SendError(SendFail.refused, 'missing'));
        if (!s.hasAnyData) return const SendOutcome(skipped: 1, error: SendError(SendFail.refused, 'blank'));
        // 1.0.0+18 (Chris, Dec 16 8:50 AM): a "Waiting on project" day is no
        // longer held; it sends now with no Master record, like a blank WO.
        if (dayHeldForDelete(loc.day)) {
          // r3: a hub delete for this day goes first; this waits behind it.
          _queue('sample', s.id, heldForDeleteDetail);
          if (dayNotesNeedSend(loc.day)) _queue('daynotes', loc.day.id, heldForDeleteDetail);
          await changed();
          return SendOutcome(queued: 1, error: _heldError(loc.day));
        }
        if (_dayHasQueuedSamples(loc.day, except: s)) {
          // r4: the day's queued sends go first, and with this one in
          // ascending sample number.
          _sending = true;
          notifyListeners();
          try {
            final sentBefore = s.sentAt; // 1.0.0+17
            final (_, err) = await _sendInOrder(loc.project, loc.day, also: [s]);
            final mineInQueue = outbox.where((o) => o.kind == 'sample' && o.id == s.id).firstOrNull; // 1.0.0+17
            // 1.0.0+17: a sample that went out now while waiting for its WO
            // stays queued as awaitingWo so it links later. That entry is not
            // "still queued" for this send's result. Only when this send wrote
            // it (sentAt moved): one held back behind an earlier failure keeps
            // its old sentAt and is still reported as queued.
            final mine = mineInQueue != null && (mineInQueue.lastError == awaitingWoDetail || mineInQueue.lastError == heldFileDetail) && s.sentAt != sentBefore ? null : mineInQueue; // 1.0.0+18 r5 R5-1: heldFile too
            if (mine == null) {
              if (err == null && dayNotesNeedSend(loc.day)) {
                try {
                  await _sendDayNotesNow(loc.project, loc.day);
                  _unqueue('daynotes', loc.day.id);
                } catch (_) {
                  _queue('daynotes', loc.day.id, 'retry');
                }
              }
              return const SendOutcome(sent: 1);
            }
            if (mine.lastError == SendFail.refused.name) return SendOutcome(failed: 1, error: err);
            return SendOutcome(queued: 1, error: err ?? const SendError(SendFail.refused));
          } finally {
            _sending = false;
            await changed();
          }
        }
        _sending = true;
        notifyListeners();
        try {
          await _sendSampleNow(loc.project, loc.day, s);
          _unqueue('sample', s.id);
          if (dayNotesNeedSend(loc.day)) {
            try {
              await _sendDayNotesNow(loc.project, loc.day);
              _unqueue('daynotes', loc.day.id);
            } catch (_) {
              _queue('daynotes', loc.day.id, 'retry');
            }
          }
          return const SendOutcome(sent: 1);
        } catch (e) {
          final err = classifyError(e);
          if (err.reason == SendFail.offline || err.reason == SendFail.signIn) {
            _queue('sample', s.id, err.reason.name);
            return SendOutcome(queued: 1, error: err);
          }
          // Refused (4xx): kept, badged and retried later.
          if (err.reason == SendFail.refused) _queue('sample', s.id, err.reason.name);
          return SendOutcome(failed: 1, error: err);
        } finally {
          _sending = false;
          await changed();
        }
      });

  /// Day-level Send to Master: every sample not yet sent (or changed since it
  /// was sent). Already-sent samples are skipped; nothing is duplicated.
  Future<SendOutcome> sendDay(FieldDay d) => _serial(() async {
        final p = projectOfDay(d);
        if (p == null) return const SendOutcome(error: SendError(SendFail.refused, 'missing'));
        // 1.0.0+18 (Chris, Dec 16 8:50 AM): "Waiting on project" no longer
        // holds the day; everything sends now with no Master record.
        if (dayHeldForDelete(d)) {
          // r3: a hub delete for this day goes first; everything waits behind it.
          var q = 0, skip = 0;
          for (final s in [...d.samples]..sort((a, b) => a.number.compareTo(b.number))) {
            if (s.isSentAndCurrent || !s.hasAnyData) {
              skip++;
              continue;
            }
            _queue('sample', s.id, heldForDeleteDetail);
            q++;
          }
          if (dayNotesNeedSend(d)) _queue('daynotes', d.id, heldForDeleteDetail);
          await changed();
          return SendOutcome(skipped: skip, queued: q, error: _heldError(d));
        }
        _sending = true;
        notifyListeners();
        var sent = 0, skipped = 0, queued = 0, failed = 0;
        var notesSent = false;
        SendError? firstErr;
        try {
          final todo = [...d.samples]..sort((a, b) => a.number.compareTo(b.number));
          // r4: a queued resend (e.g. renumbered) is sent too, in number order.
          final inQueue = {for (final o in outbox) if (o.kind == 'sample') o.id};
          var hold = false;
          for (final s in todo) {
            if ((s.isSentAndCurrent || !s.hasAnyData) && !inQueue.contains(s.id)) {
              skipped++;
              continue;
            }
            if (hold) {
              // r4: after a failure the higher numbers wait in the queue, so
              // no field sample ID is ever on two rows.
              final fe = firstErr!;
              final why = fe.reason == SendFail.offline || fe.reason == SendFail.signIn ? fe.reason.name : 'retry';
              if (!outbox.any((o) => o.kind == 'sample' && o.id == s.id)) _queue('sample', s.id, why);
              queued++;
              continue;
            }
            final hadRows = s.sentAt != null || s.hubTouched;
            try {
              await _sendSampleNow(p, d, s);
              _unqueue('sample', s.id);
              sent++;
            } catch (e) {
              final err = classifyError(e);
              firstErr ??= err;
              if (hadRows || err.reason == SendFail.offline || err.reason == SendFail.signIn) hold = true;
              if (err.reason == SendFail.offline || err.reason == SendFail.signIn) {
                _queue('sample', s.id, err.reason.name);
                queued++;
              } else {
                if (err.reason == SendFail.refused) _queue('sample', s.id, err.reason.name);
                failed++;
              }
              if (err.reason == SendFail.noWorkOrder || err.reason == SendFail.signIn) break;
            }
          }
          if (firstErr == null && dayNotesNeedSend(d)) {
            try {
              await _sendDayNotesNow(p, d);
              _unqueue('daynotes', d.id);
              notesSent = true;
            } catch (e) {
              final err = classifyError(e);
              firstErr = err;
              _queue('daynotes', d.id, err.reason.name);
            }
          } else if (dayNotesNeedSend(d)) {
            _queue('daynotes', d.id, firstErr!.reason.name);
          }
          return SendOutcome(sent: sent, skipped: skipped, queued: queued, failed: failed, notesSent: notesSent, error: firstErr);
        } finally {
          _sending = false;
          await changed();
        }
      });

  /// Resend everything queued (launch, app back in front, every minute).
  /// Stops at the first "still offline" (no signal: the rest would fail
  /// too). An item the hub refuses is badged, waits longer each time, and
  /// never blocks the items behind it.
  Future<int> retryOutbox({DateTime? now}) => _serial(() async {
        await _pullHubEditsNow(); // ADD (1.0.0+19): refresh pulls Master Pocket Mode edits
        unawaited(pullHubMixes()); // ADD (1.0.0+20)
        if (outbox.isEmpty || !hub.signedIn) return 0;
        var done = 0;
        final at = now ?? DateTime.now();
        // r3: a second pass sends, in order, what a hub delete held, once that
        // delete has gone through in the first pass.
        var held = false, freed = false, offline = false;
        for (var pass = 0; pass < 2 && !offline && (pass == 0 || (held && freed)); pass++) {
        held = false;
        // r4: days whose samples already went in this pass.
        final daysDone = <String>{};
        for (final o in [...outbox]) {
          if (!outbox.contains(o)) continue;
          if (!o.dueAt(at)) continue;
          // 1.0.0+18: a Waiting-on-project day's items are no longer held.
          // r3: a day with a hub delete still queued sends nothing else.
          if (o.kind != 'delete' && o.kind != 'pickupdelete' && o.kind != 'notesdelete' && _heldForDelete(o)) {
            held = true;
            continue;
          }
          try {
            // 1.0.0+16: still no Master record for the typed WO: stays queued.
            if (o.lastError == awaitingWoDetail && !await _linkReady(o)) continue;
            if (o.kind == 'sample') {
              final loc = findSample(o.id);
              if (loc == null) {
                _unqueue(o.kind, o.id);
                continue;
              }
              // r4: all of the day's queued samples go now, in ascending
              // sample number (never queue order); the first that does not
              // go holds the higher numbers.
              if (!daysDone.add(loc.day.id)) continue;
              final (n, err) = await _sendInOrder(loc.project, loc.day, dueAt: at);
              done += n;
              if (err?.reason == SendFail.offline) {
                offline = true;
                break;
              }
              continue;
            } else if (o.kind == 'daynotes') {
              final loc = findDay(o.id);
              if (loc == null) {
                _unqueue(o.kind, o.id);
                continue;
              }
              await _sendDayNotesNow(loc.project, loc.day);
            } else if (o.kind == 'delete') {
              await _deleteSampleFromHub(o.id);
              deleteDays.remove(o.id);
              freed = true;
            } else if (o.kind == 'notesdelete') {
              await hub.deleteRows(['daynotes-${o.id}']);
            } else if (o.kind == 'pickupdelete') {
              await _deletePickupRows(o.id);
            } else if (o.kind == 'pickup') {
              final job = pickupJobs[o.id] ?? pickupLookup?.call(o.id);
              if (job == null) {
                _unqueue(o.kind, o.id);
                continue;
              }
              await _sendPickupNow(job.$1, job.$2);
            }
            _unqueue(o.kind, o.id);
            done++;
          } catch (e) {
            final err = classifyError(e);
            _queue(o.kind, o.id, err.reason.name);
            if (err.reason == SendFail.refused) o.lastAttemptAt = at;
            if (err.reason == SendFail.offline) {
              offline = true;
              break;
            }
            // noWorkOrder / refused: keep it queued with the reason so the
            // day shows it. Never dropped silently.
          }
        }
        }
        await changed();
        return done;
      });

  /// r3: an item of a day whose hub delete is still queued.
  bool _heldForDelete(OutboxItem o) {
    final d = _dayOfItem(o);
    return d != null && dayHeldForDelete(d);
  }

  FieldDay? _dayOfItem(OutboxItem o) {
    FieldDay? d;
    if (o.kind == 'sample') {
      d = findSample(o.id)?.day;
    } else if (o.kind == 'daynotes') {
      d = findDay(o.id)?.day;
    } else if (o.kind == 'pickup') {
      final job = pickupJobs[o.id] ?? pickupLookup?.call(o.id);
      if (job != null && job.$1.dayId.isNotEmpty) d = _dayById(job.$1.dayId);
    }
    return d;
  }

  // ---------- pickup ----------

  /// Pickups waiting to send (kept in memory and rebuilt by the pickup store
  /// on launch; the pickup itself is saved by the pickup store).
  final Map<String, (pk.Pickup, pk.Project)> pickupJobs = {};

  /// Finds a saved pickup after a restart (wired to the pickup store).
  (pk.Pickup, pk.Project)? Function(String pickupId)? pickupLookup;

  Future<void> _sendPickupNow(pk.Pickup pickup, pk.Project project) async {
    final day = pickup.dayId.isEmpty ? null : _dayById(pickup.dayId);
    // 1.0.0+18: worked out again on every full send (see _sendPickupPart).
    _awaitingLink.remove('pickup:${pickup.id}');
    // 1.0.0+18 (Chris, Dec 16 8:48 AM): each line from a test carries that
    // test's own actual cast date and time.
    if (day != null && refreshPickupCasts(pickup, day) && (pickupHooks.store?.pickups.contains(pickup) ?? false)) {
      await pickupHooks.store!.updatePickup(pickup);
    }
    // r7: a day with no real typed WO and no Master link has nothing to send
    // the pickup under, so the pickup goes by its samples' WOs instead.
    final groups = day != null && !isValidWo(day.woNumber) && (day.workOrderId ?? '').isEmpty ? _pickupWoGroups(pickup, day) : const <(String, List<pk.Sample>)>[];
    if (groups.isEmpty) {
      pickupLinks[pickup.id] = await _sendPickupPart(pickup, project) ?? '';
      await _dropStalePickupRows(pickup.id, {'pickup-${pickup.id}'});
      return;
    }
    if (groups.length == 1) {
      // Every sample on one WO: the whole pickup goes to it.
      await _sendPickupPart(_pickupCopy(pickup, groups.first.$1, pickup.samples), project, wo: groups.first.$1);
      await _dropStalePickupRows(pickup.id, {'pickup-${pickup.id}'});
      return;
    }
    // Different WOs: one pickup per WO, each with its own samples and a copy
    // of the photos, each resolved, held and retried on its own.
    final keys = <String>{};
    Object? failed;
    for (final g in groups) {
      final sub = _pickupCopy(pickup, g.$1, g.$2);
      final key = g.$1.isEmpty ? 'pickup-${pickup.id}' : 'pickup-${pickup.id}-${g.$1}';
      try {
        await _sendPickupPart(sub, project, wo: g.$1.isEmpty ? null : g.$1, key: key, files: g.$1.isEmpty ? '' : '-${g.$1}', markSent: false);
        keys.add(key);
        // r8: recorded as soon as it sends, with the earlier keys kept, so a
        // part sent while another is held is still known to a later send or delete.
        _rememberPickupKey(pickup.id, key);
      } catch (e) {
        final err = classifyError(e);
        if (err.reason == SendFail.offline || err.reason == SendFail.signIn) rethrow;
        failed ??= err;
      }
    }
    // A part held (WO not in Master yet) keeps the whole pickup queued.
    if (failed != null) throw failed;
    sentPickups.add(pickup.id);
    await _dropStalePickupRows(pickup.id, keys);
  }

  /// r7: a pickup's samples grouped by the valid WO typed on their test, in
  /// sample order. Empty when no sample has one (the pickup stays unlinked,
  /// as before). With several WOs a last group with an empty WO holds the
  /// samples that have none yet (left out when it is only blank lines).
  List<(String, List<pk.Sample>)> _pickupWoGroups(pk.Pickup pickup, FieldDay day) {
    final by = <String, List<pk.Sample>>{};
    final none = <pk.Sample>[];
    for (final s in pickup.samples) {
      final t = day.samples.where((x) => x.id == s.testId);
      final wo = s.testId.isEmpty || t.isEmpty ? '' : sampleWo(day, t.first);
      if (wo.isEmpty) {
        none.add(s);
      } else {
        (by[wo] ??= []).add(s);
      }
    }
    if (by.isEmpty) return const [];
    if (by.length == 1) return [(by.keys.first, pickup.samples)];
    final out = [for (final e in by.entries) (e.key, e.value)];
    final left = [for (final s in none) if (s.testId.isNotEmpty || s.total > 0) s];
    if (left.isNotEmpty) out.add(('', left));
    return out;
  }

  /// The pickup as sent to one WO: same pickup, its own samples, the photos
  /// copied, and the WO line showing that WO.
  pk.Pickup _pickupCopy(pk.Pickup p, String wo, List<pk.Sample> samples) => pk.Pickup(
        id: p.id,
        projectId: p.projectId,
        title: p.title,
        jobSite: p.jobSite,
        workOrder: wo.isEmpty ? p.workOrder : wo,
        date: p.date,
        lat: p.lat,
        lon: p.lon,
        instructions: p.instructions,
        samples: samples,
        photos: [...p.photos],
        createdAt: p.createdAt,
        deletedAt: p.deletedAt,
        isSample: p.isSample,
        dayId: p.dayId,
      );

  /// Hub row keys a pickup's last full send wrote, only kept when it was split
  /// (a pickup sent whole is just its own key).
  Map<String, List<String>> pickupKeys = {};

  /// r8: a part key written by a split send, added to the keys known for this
  /// pickup (the earlier ones kept; none known yet means the whole row).
  void _rememberPickupKey(String id, String key) {
    final known = pickupKeys[id] ?? ['pickup-$id'];
    if (!known.contains(key)) pickupKeys[id] = [...known, key];
  }

  /// After a full send: rows an earlier send of this pickup wrote under other
  /// keys (it was whole and is now split, or the reverse) are removed so Master
  /// never shows the same pickup twice.
  Future<void> _dropStalePickupRows(String id, Set<String> now) async {
    final base = 'pickup-$id';
    final before = pickupKeys[id] ?? [base];
    final stale = [for (final k in before) if (!now.contains(k)) k];
    if (stale.isNotEmpty) await hub.deleteRows(stale);
    if (now.length == 1 && now.first == base) {
      pickupKeys.remove(id);
    } else {
      pickupKeys[id] = now.toList();
    }
  }

  /// Removes every hub row this pickup may have: its own key and any split keys.
  Future<void> _deletePickupRows(String id) async {
    await hub.deleteRows({'pickup-$id', ...?pickupKeys[id]}.toList());
    pickupKeys.remove(id);
  }

  /// Returns the Master record id the row went to (null = none).
  Future<String?> _sendPickupPart(pk.Pickup pickup, pk.Project project, {String? wo, String? key, String files = '', bool markSent = true}) async {
    // Opened from a day: it goes on that day's Master work order, like the tests.
    final day = pickup.dayId.isEmpty ? null : _dayById(pickup.dayId);
    // r5: from a day, the WO shown is the day's current typed WO (the copy on
    // the pickup can be blank or list several WOs), checked against the link.
    // r7: a part sent by its samples' WO is looked up by that WO instead.
    final target = wo != null
        ? await hub.resolve(woNumber: wo, requireWorkOrder: false)
        : await hub.resolve(workOrderId: day?.workOrderId, woNumber: day != null ? day.woNumber : pickup.workOrder, requireWorkOrder: false);
    final pictures = await _uploadPickupPictures(target, pickup, files);
    await hub.upsert(
      target,
      HubRecord(
        recordType: 'pickup_request',
        testKey: key ?? 'pickup-${pickup.id}',
        testDate: isoDay(pickup.date),
        details: {
          'schema': 'merk_crete_pro_pickup_request_v1',
          'project': {'name': project.name, 'number': project.number},
          ...pickup.toJson(),
          ...pictures,
          if (pickup.dayId.isNotEmpty) ...{
            'day_id': pickup.dayId,
            // r6: from a day, the row's WO is the day's typed WO, the same one
            // the pickup was resolved with, so it matches its link.
            'work_order_number': day != null && isValidWo(day.woNumber)
                ? normalizeWo(day.woNumber)
                : (wo ?? (isValidWo(pickup.workOrder) ? normalizeWo(pickup.workOrder) : '')),
            'work_date': isoDay(pickup.date),
          },
          'route': pickupRoutes[pickup.id] ?? const [],
          'report_text': pkr.buildReport(pickup: pickup, project: project),
          'total_cylinders': pickup.totalCylinders,
          'total_beams': pickup.totalBeams,
        },
      ),
    );
    // 1.0.0+18: sent with no Master record while it names a real WO: kept
    // quietly queued (awaitingWo), sent again once Master has that WO.
    final named = wo ?? (day != null ? day.woNumber : pickup.workOrder);
    if (target.workOrderId == null && isValidWo(named)) _awaitingLink.add('pickup:${pickup.id}');
    confirmPickup(pickup, DateTime.now());
    if (markSent) sentPickups.add(pickup.id);
    return target.workOrderId;
  }

  /// The pickup's photos, its map picture (pin) and its traced route picture
  /// go to the hub's file store, the same for a pickup made from the Pickup
  /// screen or from a day. Returns the hub paths to put on the pickup row
  /// (empty when there is nowhere to put files yet). No signal / signed out
  /// stops the whole send so it is retried; any other picture trouble never
  /// stops the request itself from reaching the hub.
  Future<Map<String, dynamic>> _uploadPickupPictures(HubTarget target, pk.Pickup pickup, [String part = '']) async {
    final out = <String, dynamic>{};
    // 1.0.0+18 r2 (Chris, Dec 16: "leave nothing"): with no project the files
    // go to the hub unfiled folder; the send after the link moves them.
    Future<String?> place(String name, HubFile f) async {
      // 1.0.0+18 r5 R5-1: a file the hub refused is logged once and held, and
      // the pickup's other files still go; every later send writes it again.
      final heldFile = 'pickup|$name|';
      final refusedKey = '$heldFile${contentHashOf(base64Encode(f.bytes))}';
      final String path;
      try {
        path = await _placeFile(target, name, f, unfiledPath: unfiledFiles[name] ?? '');
      } catch (e) {
        final err = classifyError(e);
        if (err.reason == SendFail.offline || err.reason == SendFail.signIn) rethrow;
        _fileNotFiled(heldFile, refusedKey, name, err);
        return null;
      }
      refusedFiles.removeWhere((k) => k.startsWith(heldFile)); // 1.0.0+18 r5 R5-1: filed, no longer held
      if (isUnfiledPath(path)) {
        unfiledFiles[name] = path;
      } else {
        unfiledFiles.remove(name);
      }
      return path;
    }
    final liveHeld = <String>{}; // 1.0.0+18 r6 R6-1
    try {
      final photos = <Map<String, dynamic>>[];
      for (var i = 0; i < pickup.photos.length; i++) {
        final ph = pickup.photos[i];
        final entry = <String, dynamic>{...ph.toJson()};
        final bytes = await _pickupPhotoBytes(ph);
        if (bytes != null) {
          liveHeld.add('pickup|crete-pro-pickup-${pickup.id}$part-photo-${i + 1}.jpg|'); // 1.0.0+18 r6 R6-1
          final hp = await place( // 1.0.0+18 r2: was hub.uploadFile
            'crete-pro-pickup-${pickup.id}$part-photo-${i + 1}.jpg',
            HubFile(name: ph.name, bytes: bytes, mime: 'image/jpeg', note: 'MERK Crete Pro pickup photo · ${pickup.title}'),
          );
          if (hp != null) entry['hub_path'] = hp; // 1.0.0+18 r3 F4
        }
        photos.add(entry);
        out['photos'] = photos;
      }
      if (pickup.hasLocation) {
        // 1.0.0+13: the combined pin map + route picture; drawn card as fallback.
        liveHeld.add('pickup|crete-pro-pickup-${pickup.id}$part-map.png|'); // 1.0.0+18 r6 R6-1
        final map = await combinedPickupMap(pickup) ?? await renderMapCard(lat: pickup.lat!, lon: pickup.lon!);
        final mp = await place( // 1.0.0+18 r2: was hub.uploadFile
          'crete-pro-pickup-${pickup.id}$part-map.png',
          HubFile(name: 'pickup-map.png', bytes: map, mime: 'image/png', note: 'MERK Crete Pro pickup map · ${pickup.title}'),
        );
        if (mp != null) out['map_image'] = mp; // 1.0.0+18 r3 F4
      }
      final route = await pickupHooks.routeImage?.call(pickup);
      if (route != null && route.isNotEmpty) {
        liveHeld.add('pickup|crete-pro-pickup-${pickup.id}$part-route.png|'); // 1.0.0+18 r6 R6-1
        final rp = await place( // 1.0.0+18 r2: was hub.uploadFile
          'crete-pro-pickup-${pickup.id}$part-route.png',
          HubFile(name: 'pickup-route.png', bytes: route, mime: 'image/png', note: 'MERK Crete Pro pickup route · ${pickup.title}'),
        );
        if (rp != null) out['route_image'] = rp; // 1.0.0+18 r3 F4
      }
      // 1.0.0+18 r6 R6-1: a held pickup file whose phone copy is gone (photo
      // removed or its bytes missing, map/route picture no longer drawn) is
      // dropped, so the pickup stops being re-sent. Only this pickup+part.
      final pfx = 'pickup|crete-pro-pickup-${pickup.id}$part-';
      refusedFiles.removeWhere(
        (k) => (k.startsWith('${pfx}photo-') || k.startsWith('${pfx}map.png|') || k.startsWith('${pfx}route.png|')) && !liveHeld.any(k.startsWith),
      );
    } catch (e) {
      final err = classifyError(e);
      if (err.reason == SendFail.offline || err.reason == SendFail.signIn) throw err;
    }
    return out;
  }

  /// A pickup photo's bytes: in memory, else from its file on the phone
  /// (`pickup_photos/<id>.jpg`, same documents folder the pickup store uses).
  Future<Uint8List?> _pickupPhotoBytes(pk.PickupPhoto ph) async {
    if (ph.hasBytes) return Uint8List.fromList(ph.bytes!);
    final rel = ph.relativePath;
    if (rel == null || rel.isEmpty) return null;
    try {
      final docs = await _docs();
      final f = rel.startsWith('/') ? File('${docs.path}/${rel.split('/').last}') : File('${docs.path}/$rel');
      return f.existsSync() ? await f.readAsBytes() : null;
    } catch (_) {
      return null;
    }
  }

  FieldDay? _dayById(String id) {
    for (final p in projects) {
      for (final d in p.days) {
        if (d.id == id) return d;
      }
    }
    return null;
  }

  /// Traced pickup routes (lat/lon points), by pickup id.
  Map<String, List<List<double>>> pickupRoutes = {};

  /// Pickups emailed or saved to the hub (the "Sent ✓" mark).
  Set<String> sentPickups = {};

  /// Email / send pressed on a pickup: save it to the hub (queued when
  /// offline) and add the confirmation line to the matching samples.
  Future<SendOutcome> sendPickup(pk.Pickup pickup, pk.Project project, {bool emailed = false}) => _serial(() async {
        pickupJobs[pickup.id] = (pickup, project);
        if (emailed) {
          confirmPickup(pickup, DateTime.now());
          sentPickups.add(pickup.id);
        }
        final pday = pickup.dayId.isEmpty ? null : _dayById(pickup.dayId);
        // 1.0.0+18 (Chris, Dec 16 8:50 AM): a "Waiting on project" day's
        // pickup is no longer held; it sends now with no Master record.
        if (pday != null && dayHeldForDelete(pday)) {
          // r3: a hub delete for this day goes first.
          _queue('pickup', pickup.id, heldForDeleteDetail);
          await changed();
          return SendOutcome(queued: 1, error: _heldError(pday));
        }
        if (!hub.signedIn) {
          _queue('pickup', pickup.id, 'signIn');
          await changed();
          return const SendOutcome(queued: 1, error: SendError(SendFail.signIn));
        }
        if (pday != null && _dayHasQueuedSamples(pday)) {
          // r4: the day's queued sample sends go first, in number order.
          final pp = projectOfDay(pday);
          if (pp != null) await _sendInOrder(pp, pday);
        }
        try {
          await _sendPickupNow(pickup, project);
          _unqueue('pickup', pickup.id);
          await changed();
          return const SendOutcome(sent: 1);
        } catch (e) {
          final err = classifyError(e);
          _queue('pickup', pickup.id, err.reason.name);
          await changed();
          return SendOutcome(queued: 1, error: err);
        }
      });

  /// "Pickup request sent: confirmed · date time" goes on every sample of
  /// the day with this work order (cast before the pickup was sent).
  void confirmPickup(pk.Pickup pickup, DateTime at) {
    if (pickup.dayId.isNotEmpty) {
      // Opened from a day: only the tests on this pickup get the line.
      final ids = {for (final s in pickup.samples) s.testId};
      final d = _dayById(pickup.dayId);
      for (final s in d?.samples ?? const <FieldSample>[]) {
        if (!ids.contains(s.id) || s.pickupConfirmedAt != null) continue;
        final cast = s.times[TruckTime.cast] ?? s.times[TruckTime.sampled] ?? s.createdAt;
        if (cast.isAfter(at)) continue;
        s.pickupConfirmedAt = at;
        if (s.sentHash != null) _queue('sample', s.id, 'pickup');
      }
      return;
    }
    final wo = normalizeWo(pickup.workOrder).toLowerCase();
    for (final p in projects) {
      for (final d in p.days) {
        final match = wo.isNotEmpty
            ? normalizeWo(d.woNumber).toLowerCase() == wo
            : (p.name.trim().toLowerCase() == pickup.jobSite.trim().toLowerCase() && isoDay(d.date) == isoDay(pickup.date));
        if (!match) continue;
        for (final s in d.samples) {
          if (s.pickupConfirmedAt != null) continue;
          final cast = s.times[TruckTime.cast] ?? s.times[TruckTime.sampled] ?? s.createdAt;
          if (cast.isAfter(at)) continue;
          s.pickupConfirmedAt = at;
          // Already in Master: resend (same row) so it shows the pickup line.
          if (s.sentHash != null) _queue('sample', s.id, 'pickup');
        }
      }
    }
  }

  // ---------- pickup outbox persistence ----------

  Map<String, dynamic> pickupRoutesJson() => {for (final e in pickupRoutes.entries) e.key: e.value};

  @override
  void dispose() {
    remote.dispose();
    super.dispose();
  }

  // ---------- ADD (1.0.0+19): Master +20 Pocket Mode hub edits ----------

  /// Per sample id: the spoken fields as both sides last agreed (after a
  /// Crete send or a pull), plus 'hub_unit_weight' when a hub unit weight is
  /// kept for a sample with no gross/tare. Saved under 'hubMerge'.
  Map<String, Map<String, String>> hubMerge = {};

  /// Longest a hub read for the merge may take before the send goes on
  /// without it (a hung connection never holds a send).
  static const hubMergeTimeout = Duration(seconds: 10);

  Iterable<(FieldDay, FieldSample)> get _allSamples sync* {
    for (final p in projects) {
      for (final d in p.days) {
        for (final s in d.samples) {
          yield (d, s);
        }
      }
    }
  }

  void _applyHubUnitWeights() {
    for (final (_, s) in _allSamples) {
      s.hubUnitWeight = hubMerge[s.id]?['hub_unit_weight'] ?? '';
    }
  }

  /// Crete's own value of a spoken field, as it would be sent.
  String _localSpoken(FieldDay d, FieldSample s, String f) => switch (f) {
        'concrete_temp' => (s.results[ResultField.concrete] ?? '').trim(),
        'air_temp' => (s.results[ResultField.ambient] ?? '').trim(),
        'slump' => (s.results[ResultField.slump] ?? '').trim(),
        'air_percent' => (s.results[ResultField.air] ?? '').trim(),
        'unit_weight' => s.unitWeightText.trim(),
        _ => effectiveInfo(s, 'sample_remarks', day: d).trim(),
      };

  void _setLocalSpoken(FieldSample s, String f, String v) {
    switch (f) {
      case 'concrete_temp':
        s.results[ResultField.concrete] = v;
      case 'air_temp':
        s.results[ResultField.ambient] = v;
      case 'slump':
        s.results[ResultField.slump] = v;
      case 'air_percent':
        s.results[ResultField.air] = v;
      case 'remarks':
        s.info['sample_remarks'] = v;
    }
  }

  /// Merges one hub row into its local sample.
  void _mergeHubRow(FieldDay d, FieldSample s, Map<String, dynamic> details) {
    final hub = hubSpokenFields(details);
    final st = hubMerge.putIfAbsent(s.id, () => <String, String>{});
    // +18 sample never merged by +19: no local edit since its last send.
    final unchanged = st.isEmpty && s.isSentAndCurrent;
    for (final f in hubMergeFields) {
      final h = hub[f] ?? '';
      if (f == 'unit_weight') {
        if (_calculatedUw(s)) {
          // Calculated from gross/tare/VOM in Crete: Crete's calculation wins.
          s.hubUnitWeight = '';
          st.remove('hub_unit_weight');
          st[f] = s.unitWeightText.trim();
          continue;
        }
        final local = s.hubUnitWeight;
        final merged = mergeHubField(local: local, hub: h, base: st[f], unchangedSinceSend: unchanged);
        s.hubUnitWeight = merged;
        if (merged.isNotEmpty) {
          st['hub_unit_weight'] = merged;
        } else {
          st.remove('hub_unit_weight');
        }
        // Base = what the hub holds once Crete agrees with it; a kept local
        // edit leaves the old base, so it still wins on the next merge.
        if (hubSameValue(merged, h) || h.isEmpty) st[f] = merged;
        continue;
      }
      final local = _localSpoken(d, s, f);
      final merged = mergeHubField(local: local, hub: h, base: st[f], unchangedSinceSend: unchanged);
      if (merged != local) _setLocalSpoken(s, f, merged);
      if (hubSameValue(merged, h) || h.isEmpty) st[f] = merged;
    }
  }

  /// After a send: what went out is the agreed value.
  void _noteHubBaseAfterSend(FieldSample s) {
    final loc = findSample(s.id);
    if (loc == null || hub is! HubSampleReader) return;
    final st = hubMerge.putIfAbsent(s.id, () => <String, String>{});
    for (final f in hubMergeFields) {
      st[f] = _localSpoken(loc.day, s, f);
    }
  }

  bool _calculatedUw(FieldSample s) {
    final n = s.netWeight;
    final v = double.tryParse(s.vom.trim());
    return n != null && v != null && v > 0;
  }

  static Map<String, dynamic> _mrgMap(Object? v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

  /// Reads the hub rows for [samples] and merges them. Never throws.
  /// Returns true if a local sample value changed.
  Future<bool> _mergeFromHub(List<(FieldDay, FieldSample)> samples) async {
    final reader = hub;
    if (reader is! HubSampleReader || samples.isEmpty || !hub.signedIn) return false;
    final List<Map<String, dynamic>> rows;
    try {
      rows = await (reader as HubSampleReader).readSampleRows([for (final x in samples) x.$2.id]).timeout(hubMergeTimeout);
    } catch (e) {
      debugPrint('Crete Pro hub merge skipped (offline or hub read failed): $e');
      return false;
    }
    final byKey = <String, Map<String, dynamic>>{};
    for (final r in rows) {
      byKey.putIfAbsent('${r['test_key']}', () => r);
    }
    var any = false;
    final stateBefore = jsonEncode(hubMerge);
    for (final (d, s) in samples) {
      final r = byKey[s.id];
      if (r == null) continue; // no matching hub row: nothing to merge
      try {
        final before = s.contentHash() + s.hubUnitWeight;
        _mergeHubRow(d, s, _mrgMap(r['details']));
        if (s.contentHash() + s.hubUnitWeight != before) any = true;
      } catch (e) {
        debugPrint('Crete Pro hub merge skipped for ${s.id}: $e');
      }
    }
    if (!any && jsonEncode(hubMerge) != stateBefore) await save();
    return any;
  }

  /// Before a sample is written to the hub: pull Master's edits into it.
  Future<void> _mergeHubBeforeSend(FieldDay d, FieldSample s) async {
    if (hub is! HubSampleReader) return;
    await _mergeFromHub([(d, s)]);
  }

  Future<void> _pullHubEditsNow() async {
    if (hub is! HubSampleReader) return;
    final sent = [for (final x in _allSamples) if (x.$2.sentAt != null || x.$2.hubTouched) x];
    if (await _mergeFromHub(sent)) {
      await changed();
    }
  }

  /// Pulls Master +20 Pocket Mode edits from the hub into every sample that
  /// has been sent (app load, refresh). Safe offline: does nothing then.
  Future<void> pullHubEdits() => _serial(_pullHubEditsNow);

  // ---------- ADD (1.0.0+20): Hub mix_designs, zero-click ----------

  /// Saved mix id -> what the Hub has for it (hub row, project, work orders).
  Map<String, HubMixLink> hubMixLinks = {};

  /// Samples whose mix Crete put on by itself from the day's linked Hub mix
  /// (still marked carried). A ticket for another mix may replace it.
  final Set<String> autoMixSamples = {};

  bool _mixPulling = false;

  /// Hub projects this phone knows: project links, plus the project of any
  /// linked work order whose project id is not known yet.
  Future<Set<String>> _hubProjectIds(HubMixDesigns h) async {
    final ids = <String>{};
    for (final p in projects) {
      if (p.deletedAt != null) continue;
      final hp = (p.hubProjectId ?? '').trim();
      if (hp.isNotEmpty) ids.add(hp);
      for (final d in p.days) {
        final wo = (d.workOrderId ?? '').trim();
        if (hp.isEmpty && wo.isNotEmpty) {
          try {
            final pid = await h.projectOfWorkOrder(wo);
            if (pid != null && pid.isNotEmpty) {
              p.hubProjectId = pid;
              ids.add(pid);
            }
          } catch (_) {}
        }
      }
    }
    return ids;
  }

  /// Pulls public.mix_designs for every linked project into Saved Mixes and
  /// puts the day's linked mix on samples that have no mix yet. Safe offline
  /// or signed out: does nothing then, and never throws.
  Future<void> pullHubMixes() async {
    final h = hub;
    if (h is! HubMixDesigns) return;
    final mixesHub = h as HubMixDesigns;
    if (!hub.signedIn) return;
    // A pull already running may have started before this project/day was
    // linked: wait for it, then pull again.
    while (_mixPulling) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    _mixPulling = true;
    try {
      final ids = await _hubProjectIds(mixesHub);
      var changedAny = false;
      if (ids.isNotEmpty) {
        final rows = await mixesHub.readMixDesigns(ids.toList());
        if (mergeHubMixRows(mixes, hubMixLinks, rows)) changedAny = true;
      }
      if (autoApplyHubMixes()) changedAny = true;
      if (await pullWoSpecimens()) changedAny = true; // ADD (1.0.0+21)
      if (changedAny) {
        await changed();
      }
    } catch (e) {
      debugPrint('Crete Pro mix pull skipped: $e');
    } finally {
      _mixPulling = false;
    }
  }

  /// Zero-click: on a day whose work order has exactly one mix tied to it on
  /// the Hub, every unsent sample with no mix gets that mix (marked carried,
  /// so an untouched sample still counts as blank and is never sent). A
  /// sample that already has a mix (picked, carried from the last sample, or
  /// read from a ticket) is left alone. Returns true when anything changed.
  bool autoApplyHubMixes() {
    var any = false;
    for (final p in projects) {
      if (p.deletedAt != null) continue;
      for (final d in p.days) {
        if (d.deletedAt != null) continue;
        final m = linkedMixForWorkOrder(mixes, hubMixLinks, d.workOrderId);
        if (m == null) continue;
        for (final s in d.samples) {
          if (s.sentAt != null) continue;
          if (s.mixRefId != null || s.mix.values.any((v) => v.trim().isNotEmpty)) continue;
          final blankBefore = !s.hasAnyData;
          applyMixToSample(s, m);
          autoMixSamples.add(s.id);
          if (blankBefore || s.carried.isNotEmpty) {
            for (final e in s.mix.entries) {
              s.carried['mix:${e.key}'] = e.value;
            }
            if (s.photos.any((ph) => ph.kind == 'mix_design')) s.carried['photos'] = '${s.photos.length}';
          }
          any = true;
        }
      }
    }
    return any;
  }

  /// After a truck ticket read: when the ticket's Mix ID matches a saved mix
  /// (now including mixes pulled from the Hub), fill that mix's spec blanks
  /// on the sample; when the ticket printed no Mix ID and the sample's mix
  /// was put on by Crete from the day's linked mix, keep it and fill its
  /// blanks. Ticket values already on the sample are never overwritten.
  /// Returns true when anything changed.
  bool combineSavedMixAfterTicket(FieldSample s) {
    final f = s.ticketRead['fields'];
    String ticketMix = '';
    if (f is Map) {
      for (final k in const ['mix_id', 'mix_design_number', 'mix_number']) {
        final v = '${f[k] ?? ''}'.trim();
        if (v.isNotEmpty && v.toLowerCase() != 'null') {
          ticketMix = v;
          break;
        }
      }
    }
    SavedMix? m;
    if (ticketMix.isNotEmpty) {
      for (final x in mixes) {
        if (mixKey(x.mixId) == mixKey(ticketMix)) {
          m = x;
          break;
        }
      }
    } else if (autoMixSamples.contains(s.id) && s.mixRefId != null) {
      m = mixById(s.mixRefId);
    }
    if (m == null) return false;
    var any = false;
    if (s.mixRefId == null) {
      s.mixRefId = m.id;
      if (s.mixNickname.trim().isEmpty) s.mixNickname = m.nickname;
      if (s.mixMaterials.isEmpty) s.mixMaterials = [...m.materials];
      any = true;
    } else if (s.mixRefId != m.id) {
      return false;
    }
    for (final e in m.fields.entries) {
      if (e.value.trim().isEmpty) continue;
      if ((s.mix[e.key] ?? '').trim().isEmpty) {
        s.mix[e.key] = e.value;
        any = true;
      }
    }
    return any;
  }

  // ---------- ADD (1.0.0+21): work order Test specimens, zero-click ----------

  /// Day id -> {'wo': linked work order id, 'plans': the specimen plans}
  /// parsed from that work order (saved, so it works offline and for samples
  /// added later on the same day).
  Map<String, Map<String, dynamic>> woSpecimens = {};

  /// Sample id -> the break list Crete put on it from the work order, so a
  /// later change on the Hub can follow while the inspector has not edited it.
  Map<String, String> autoSpecimens = {};

  static const defaultBreaks = ['7', '28', '28', '28', 'H'];

  /// Reads details + work_instructions of every linked work order (read
  /// only), saves the parsed specimen plans per day, then applies them.
  /// Safe offline or signed out: does nothing then, and never throws.
  /// Returns true when anything changed.
  Future<bool> pullWoSpecimens() async {
    final h = hub;
    var any = autoApplyWoSpecimens();
    if (h is! HubWorkOrderSpecimens || !hub.signedIn) return any;
    final src = h as HubWorkOrderSpecimens;
    final ids = <String>{};
    for (final p in projects) {
      if (p.deletedAt != null) continue;
      for (final d in p.days) {
        final wo = (d.workOrderId ?? '').trim();
        if (d.deletedAt == null && wo.isNotEmpty) ids.add(wo);
      }
    }
    if (ids.isEmpty) return any;
    try {
      final rows = await src.readWorkOrderSpecimens(ids.toList());
      final byWo = <String, List<SpecimenPlan>>{};
      for (final r in rows) {
        final id = '${r['id'] ?? ''}'.trim();
        if (id.isNotEmpty) byWo[id] = specimenPlansFromWorkOrder(r);
      }
      for (final p in projects) {
        for (final d in p.days) {
          final wo = (d.workOrderId ?? '').trim();
          if (wo.isEmpty || !byWo.containsKey(wo)) continue;
          final plans = byWo[wo]!;
          final before = jsonEncode(_woSpecJson(woSpecimens[d.id]));
          if (plans.isEmpty) {
            woSpecimens.remove(d.id);
          } else {
            woSpecimens[d.id] = {'wo': wo, 'plans': plans};
          }
          if (jsonEncode(_woSpecJson(woSpecimens[d.id])) != before) any = true;
        }
      }
    } catch (e) {
      debugPrint('Crete Pro work order specimens pull skipped: $e');
    }
    if (autoApplyWoSpecimens()) any = true;
    return any;
  }

  Object? _woSpecJson(Map<String, dynamic>? e) => e == null
      ? null
      : {'wo': e['wo'], 'plans': [for (final p in e['plans'] as List<SpecimenPlan>) p.toJson()]};

  /// The saved plans for [d], only while they belong to its current work order.
  List<SpecimenPlan> woSpecimenPlans(FieldDay d) {
    final e = woSpecimens[d.id];
    final wo = (d.workOrderId ?? '').trim();
    if (e == null || wo.isEmpty || e['wo'] != wo) return const [];
    return e['plans'] as List<SpecimenPlan>;
  }

  /// Zero-click: on a day linked to a work order with specimen plans, every
  /// unsent sample whose Test specimens are still the untouched default (or
  /// still what Crete put on by itself) gets the work order's cylinder count
  /// and break schedule, and its size only when the work order names one.
  /// Auto values are marked in s.carried ('specimens:breaks',
  /// 'specimens:size'), so an untouched sample still counts as blank and is
  /// never sent blank. A sample the inspector edited, or one already sent,
  /// is never changed. Returns true when anything changed.
  bool autoApplyWoSpecimens() {
    var any = false;
    for (final p in projects) {
      if (p.deletedAt != null) continue;
      for (final d in p.days) {
        if (d.deletedAt != null) continue;
        final plans = woSpecimenPlans(d);
        if (plans.isEmpty) continue;
        for (final s in d.samples) {
          if (_applyWoSpecimensTo(s, plans)) any = true;
        }
      }
    }
    return any;
  }

  bool _sameList(List<String> a, List<String> b) => a.length == b.length && [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

  bool _applyWoSpecimensTo(FieldSample s, List<SpecimenPlan> plans) {
    if (s.sentAt != null || s.deletedAt != null) return false;
    final plan = specimenPlanFor(plans, s.mix['mix_id'] ?? '');
    if (plan == null || plan.breaks.isEmpty) return false;
    final cur = s.breaks.join(',');
    final auto = autoSpecimens[s.id];
    final countTyped = s.info.containsKey('specimens_count') && s.info['specimens_count']!.trim() != '${s.breaks.length}';
    final untouched = _sameList(s.breaks, defaultBreaks) || (auto != null && auto == cur);
    var changed = false;
    if (untouched && !countTyped) {
      if (cur != plan.breaks.join(',')) {
        s.breaks = [...plan.breaks];
        changed = true;
      }
      if (autoSpecimens[s.id] != s.breaks.join(',')) {
        autoSpecimens[s.id] = s.breaks.join(',');
        s.carried['specimens:breaks'] = s.breaks.join(',');
        changed = true;
      }
      // Cylinder size: only when the work order names one, and only while
      // the size is the default or one Crete put on itself.
      final size = plan.size;
      if (size != null && s.specimenSize != size && (s.specimenSize == '4x8' || s.carried['specimens:size'] == s.specimenSize)) {
        s.specimenSize = size;
        s.carried['specimens:size'] = size;
        changed = true;
      }
    }
    return changed;
  }

  /// Pushes a mix Chris saved or scanned in Crete Pro up to
  /// public.mix_designs (source 'crete_pro') on every linked Hub project it
  /// belongs to: the project it came from, else projects whose days use it,
  /// else the only linked project. Offline, signed out, no mix ID, or no
  /// linked project: nothing is sent and nothing fails.
  Future<void> pushMixToHub(SavedMix m) async {
    final h = hub;
    if (h is! HubMixDesigns || !hub.signedIn) return;
    final mixesHub = h as HubMixDesigns;
    if (m.mixId.isEmpty) return;
    try {
      final targets = <String, List<String>>{};
      final link = hubMixLinks[m.id];
      if (link != null && link.projectId.isNotEmpty) {
        targets[link.projectId] = [];
      } else {
        for (final p in projects) {
          final hp = (p.hubProjectId ?? '').trim();
          if (p.deletedAt != null || hp.isEmpty) continue;
          for (final d in p.days) {
            for (final s in d.samples) {
              if (s.mixRefId == m.id || (s.mix['mix_id'] ?? '').trim().isNotEmpty && mixKey(s.mix['mix_id']!) == mixKey(m.mixId)) {
                final wos = targets.putIfAbsent(hp, () => []);
                final wo = (d.workOrderId ?? '').trim();
                if (wo.isNotEmpty && !wos.contains(wo)) wos.add(wo);
              }
            }
          }
        }
        if (targets.isEmpty) {
          final linked = {for (final p in projects) if (p.deletedAt == null && (p.hubProjectId ?? '').trim().isNotEmpty) p.hubProjectId!.trim()};
          if (linked.length == 1) targets[linked.first] = [];
        }
      }
      for (final e in targets.entries) {
        final id = await mixesHub.pushMixDesign(e.key, hubRowFromSavedMix(m), workOrderIds: e.value);
        final l = hubMixLinks.putIfAbsent(m.id, () => HubMixLink());
        if (l.projectId.isEmpty) l.projectId = e.key;
        if (id != null) l.hubId = id;
        for (final w in e.value) {
          if (!l.workOrderIds.contains(w)) l.workOrderIds.add(w);
        }
      }
      if (targets.isNotEmpty) await save();
    } catch (e) {
      debugPrint('Crete Pro mix push skipped: $e');
    }
  }

}

/// Sample day rows: "Deck 4K · Truck 31 · 144.2 pcf" / "in progress".
String sampleRowSubtitle(FieldSample s) {
  final parts = <String>[
    if (s.mixNickname.trim().isNotEmpty) s.mixNickname.trim() else if ((s.mix['mix_id'] ?? '').isNotEmpty) s.mix['mix_id']!,
    if (s.truck.trim().isNotEmpty) 'Truck ${s.truck.trim()}',
    s.unitWeight != null ? '${s.unitWeightText} pcf' : 'in progress',
  ];
  return parts.join(' · ');
}
