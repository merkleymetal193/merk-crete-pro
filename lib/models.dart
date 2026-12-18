import 'dart:convert';

/// Ids that never collide on one phone (time + counter).
int _idSeq = 0;
String newFieldId() {
  _idSeq = (_idSeq + 1) % 100000;
  return '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${_idSeq.toRadixString(36)}';
}

DateTime? _dt(Object? v) => v == null ? null : DateTime.tryParse('$v');
String _s(Object? v) => v == null ? '' : '$v';
Map<String, String> _strMap(Object? v) => v is Map ? {for (final e in v.entries) '${e.key}': _s(e.value)} : <String, String>{};

/// The four truck times, in remote order.
enum TruckTime { arrived, placed, sampled, cast }

extension TruckTimeLabel on TruckTime {
  String get label => switch (this) {
        TruckTime.arrived => 'Arrived',
        TruckTime.placed => 'Placed',
        TruckTime.sampled => 'Sampled',
        TruckTime.cast => 'Specimens cast',
      };
}

/// The result boxes on the Sample page, in screen order. The unit weight box
/// records its gross weight by voice.
enum ResultField { ambient, concrete, slump, unitWeight, air }

extension ResultFieldLabel on ResultField {
  String get label => switch (this) {
        ResultField.ambient => 'Ambient temp (°F)',
        ResultField.concrete => 'Concrete temp (°F)',
        ResultField.slump => 'Slump (in)',
        ResultField.unitWeight => 'Unit weight',
        ResultField.air => 'Air (%)',
      };

  /// What the phone says before the beep (Bluetooth remote double click).
  String get spoken => switch (this) {
        ResultField.ambient => 'Ambient temp',
        ResultField.concrete => 'Concrete temp',
        ResultField.slump => 'Slump',
        ResultField.unitWeight => 'Unit weight, gross',
        ResultField.air => 'Air',
      };
}

/// A saved mix (Master Mix). Storage only. The nickname is only ever typed
/// by the inspector; the reader fills the official name and the rest.
class SavedMix {
  SavedMix({required this.id, this.nickname = '', Map<String, String>? fields, this.materials = const [], DateTime? createdAt, this.sourceFile = '', this.photoPath = ''})
      : fields = fields ?? {},
        createdAt = createdAt ?? DateTime.now();

  String id;
  String nickname;
  Map<String, String> fields;
  /// Raw materials list as read (kept for the hub).
  List<dynamic> materials;
  DateTime createdAt;
  String sourceFile;
  /// Mix design picture saved on the phone (relative path), '' if none.
  String photoPath;

  String f(String k) => (fields[k] ?? '').trim();
  String get officialName => f('official_name');
  String get mixId => f('mix_id');
  String get title => nickname.trim().isNotEmpty ? nickname.trim() : (officialName.isNotEmpty ? officialName : (mixId.isNotEmpty ? mixId : 'Mix'));

  bool get isBlank => nickname.trim().isEmpty && fields.values.every((v) => v.trim().isEmpty);

  Map<String, dynamic> toJson() => {
        'id': id,
        'nickname': nickname,
        'fields': fields,
        'materials': materials,
        'createdAt': createdAt.toIso8601String(),
        'sourceFile': sourceFile,
        'photoPath': photoPath,
      };

  factory SavedMix.fromJson(Map<String, dynamic> j) => SavedMix(
        id: _s(j['id']),
        nickname: _s(j['nickname']),
        fields: _strMap(j['fields']),
        materials: j['materials'] is List ? List<dynamic>.from(j['materials'] as List) : const [],
        createdAt: _dt(j['createdAt']),
        sourceFile: _s(j['sourceFile']),
        photoPath: _s(j['photoPath']),
      );

  SavedMix copy() => SavedMix.fromJson(jsonDecode(jsonEncode(toJson())) as Map<String, dynamic>);
}

/// Air meter / unit weight measure (UW Measure). Manual entry only.
class UwMeasure {
  UwMeasure({required this.id, this.name = '', this.code = '', this.vom = '', this.tare = ''});
  String id;
  String name;
  String code;
  String vom;
  String tare;

  bool get isBlank => name.trim().isEmpty && code.trim().isEmpty && vom.trim().isEmpty && tare.trim().isEmpty;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'code': code, 'vom': vom, 'tare': tare};
  factory UwMeasure.fromJson(Map<String, dynamic> j) =>
      UwMeasure(id: _s(j['id']), name: _s(j['name']), code: _s(j['code']), vom: _s(j['vom']), tare: _s(j['tare']));
}

class FieldPhoto {
  FieldPhoto({required this.id, required this.kind, required this.path, this.name = '', this.hubPath = '', this.hubHash = ''});
  String id;
  /// truck_ticket | mix_design | cylinders
  String kind;
  /// Relative to the app documents folder.
  String path;
  String name;
  /// Where it was uploaded and the hash of the bytes then: an unchanged
  /// picture is not uploaded again on a resend.
  String hubPath;
  String hubHash;
  Map<String, dynamic> toJson() => {'id': id, 'kind': kind, 'path': path, 'name': name, 'hubPath': hubPath, 'hubHash': hubHash};
  factory FieldPhoto.fromJson(Map<String, dynamic> j) =>
      FieldPhoto(id: _s(j['id']), kind: _s(j['kind']), path: _s(j['path']), name: _s(j['name']), hubPath: _s(j['hubPath']), hubHash: _s(j['hubHash']));
}

/// One concrete sample (one truck).
class FieldSample {
  FieldSample({
    required this.id,
    required this.number,
    this.truck = '',
    this.load = '',
    this.placement = '',
    this.mixRefId,
    Map<String, String>? mix,
    this.mixNickname = '',
    Map<TruckTime, DateTime?>? times,
    this.batchedAt,
    Map<ResultField, String>? results,
    this.measureId,
    this.tare = '',
    this.gross = '',
    this.vom = '',
    Map<String, String>? info,
    this.specimenSize = '4x8',
    List<String>? breaks,
    Map<String, dynamic>? ticketRead,
    List<FieldPhoto>? photos,
    this.sentAt,
    this.sentHash,
    this.pickupConfirmedAt,
    DateTime? createdAt,
    this.deletedAt,
    this.queuedAtDelete = false,
    this.hubTouched = false,
    this.woNumber = '',
    Map<String, String>? carried,
    List<dynamic>? mixMaterials,
  })  : mix = mix ?? {},
        carried = carried ?? {},
        mixMaterials = mixMaterials ?? [],
        times = times ?? {for (final t in TruckTime.values) t: null},
        results = results ?? {for (final r in ResultField.values) r: ''},
        info = info ?? {},
        breaks = breaks ?? ['7', '28', '28', '28', 'H'],
        ticketRead = ticketRead ?? {},
        photos = photos ?? [],
        createdAt = createdAt ?? DateTime.now();

  String id;
  int number;
  String truck;
  String load;
  String placement;

  /// Saved mix this sample was loaded from (if any) and a copy of its fields
  /// at that time, so a later edit to the saved mix never changes a sent sample.
  String? mixRefId;
  Map<String, String> mix;
  String mixNickname;

  Map<TruckTime, DateTime?> times;
  DateTime? batchedAt;
  Map<ResultField, String> results;

  String? measureId;
  String tare;
  String gross;
  String vom;

  /// Test Info values the inspector typed (overrides). A key that is present
  /// but empty means "cleared on purpose".
  Map<String, String> info;
  String specimenSize;
  List<String> breaks;

  /// Work order typed on this sample; empty = use the day's.
  String woNumber;

  /// Everything the truck ticket reader returned (hub gets all info).
  Map<String, dynamic> ticketRead;
  List<FieldPhoto> photos;

  DateTime? sentAt;
  String? sentHash;
  DateTime? pickupConfirmedAt;

  /// Set while the sample is in Recently Deleted (its hub rows are kept).
  DateTime? deletedAt;

  /// It was waiting to send when moved to Recently Deleted; Restore queues it again.
  bool queuedAtDelete;

  /// A hub write for it was attempted (some rows or pictures may be there
  /// even if the send didn't finish), so a permanent delete must clean up.
  bool hubTouched;
  DateTime createdAt;

  /// What New Sample copied from the previous sample (Test Info keys, and
  /// 'mix:KEY' for the mix). Copied values alone never make a sample "have
  /// data", so an untouched New Sample is never sent.
  Map<String, String> carried;

  /// The saved mix's materials list as read from the mix design (hub gets all).
  List<dynamic> mixMaterials;

  String get name => 'Sample $number';

  TruckTime? get nextTruckTime {
    for (final t in TruckTime.values) {
      if (times[t] == null) return t;
    }
    return null;
  }

  ResultField? get nextEmptyResult {
    for (final r in ResultField.values) {
      if (r == ResultField.unitWeight) {
        if (gross.trim().isEmpty) return r;
      } else if ((results[r] ?? '').trim().isEmpty) {
        return r;
      }
    }
    return null;
  }

  double? get netWeight {
    final g = double.tryParse(gross.trim());
    final t = double.tryParse(tare.trim());
    if (g == null || t == null) return null;
    return g - t;
  }

  double? get unitWeight {
    final n = netWeight;
    final v = double.tryParse(vom.trim());
    if (n == null || v == null || v <= 0) {
      // ADD (1.0.0+19): no calculated unit weight, but Master +20 Pocket Mode
      // spoke one onto the hub row: show that one. Never saved in toJson.
      return hubUnitWeight.isEmpty ? null : double.tryParse(hubUnitWeight);
    }
    return n / v;
  }

  /// ADD (1.0.0+19): unit weight pulled from the hub (Master Pocket Mode),
  /// used only while this sample has no calculated unit weight. Kept by the
  /// store's hub-merge state, not in the sample's own saved json.
  String hubUnitWeight = '';

  String get unitWeightText {
    final n = netWeight;
    final v = double.tryParse(vom.trim());
    // ADD (1.0.0+19): hub unit weight, as the hub has it, when not calculated.
    if ((n == null || v == null || v <= 0) && hubUnitWeight.isNotEmpty) return hubUnitWeight;
    return unitWeight == null ? '' : unitWeight!.toStringAsFixed(1);
  }

  bool get hasAnyData =>
      truck.trim().isNotEmpty ||
      load.trim().isNotEmpty ||
      placement.trim().isNotEmpty ||
      batchedAt != null ||
      photos.any((p) => p.kind != 'mix_design') ||
      (photos.isNotEmpty && !carried.containsKey('photos')) ||
      ticketRead.isNotEmpty ||
      mix.entries.any((e) => e.value.trim().isNotEmpty && carried['mix:${e.key}'] != e.value) ||
      times.values.any((v) => v != null) ||
      results.values.any((v) => v.trim().isNotEmpty) ||
      gross.trim().isNotEmpty ||
      info.entries.any((e) => e.value.trim().isNotEmpty && carried[e.key] != e.value);

  Map<String, dynamic> toJson() => {
        'id': id,
        'number': number,
        'truck': truck,
        'load': load,
        'placement': placement,
        'mixRefId': mixRefId,
        'mix': mix,
        'mixNickname': mixNickname,
        'times': {for (final e in times.entries) e.key.name: e.value?.toIso8601String()},
        'batchedAt': batchedAt?.toIso8601String(),
        'results': {for (final e in results.entries) e.key.name: e.value},
        'measureId': measureId,
        'tare': tare,
        'gross': gross,
        'vom': vom,
        'info': info,
        'specimenSize': specimenSize,
        'breaks': breaks,
        'ticketRead': ticketRead,
        'photos': [for (final p in photos) p.toJson()],
        'sentAt': sentAt?.toIso8601String(),
        'sentHash': sentHash,
        'pickupConfirmedAt': pickupConfirmedAt?.toIso8601String(),
        'createdAt': createdAt.toIso8601String(),
        'carried': carried,
        'mixMaterials': mixMaterials,
        if (deletedAt != null) 'deletedAt': deletedAt!.toIso8601String(),
        if (queuedAtDelete) 'queuedAtDelete': true,
        if (hubTouched) 'hubTouched': true,
        if (woNumber.trim().isNotEmpty) 'woNumber': woNumber,
      };

  factory FieldSample.fromJson(Map<String, dynamic> j) {
    final tm = j['times'] is Map ? j['times'] as Map : const {};
    final rs = j['results'] is Map ? j['results'] as Map : const {};
    return FieldSample(
      id: _s(j['id']),
      number: (j['number'] as num?)?.toInt() ?? 1,
      truck: _s(j['truck']),
      load: _s(j['load']),
      placement: _s(j['placement']),
      mixRefId: j['mixRefId'] as String?,
      mix: _strMap(j['mix']),
      mixNickname: _s(j['mixNickname']),
      times: {for (final t in TruckTime.values) t: _dt(tm[t.name])},
      batchedAt: _dt(j['batchedAt']),
      results: {for (final r in ResultField.values) r: _s(rs[r.name])},
      measureId: j['measureId'] as String?,
      tare: _s(j['tare']),
      gross: _s(j['gross']),
      vom: _s(j['vom']),
      info: _strMap(j['info']),
      specimenSize: j['specimenSize'] == null ? '4x8' : _s(j['specimenSize']),
      breaks: j['breaks'] is List ? [for (final b in j['breaks'] as List) _s(b)] : null,
      ticketRead: j['ticketRead'] is Map ? Map<String, dynamic>.from(j['ticketRead'] as Map) : null,
      photos: [for (final p in (j['photos'] as List? ?? const [])) FieldPhoto.fromJson(Map<String, dynamic>.from(p as Map))],
      sentAt: _dt(j['sentAt']),
      sentHash: j['sentHash'] as String?,
      pickupConfirmedAt: _dt(j['pickupConfirmedAt']),
      createdAt: _dt(j['createdAt']),
      carried: _strMap(j['carried']),
      mixMaterials: j['mixMaterials'] is List ? List<dynamic>.from(j['mixMaterials'] as List) : null,
      deletedAt: _dt(j['deletedAt']),
      queuedAtDelete: j['queuedAtDelete'] == true,
      hubTouched: j['hubTouched'] == true,
      woNumber: _s(j['woNumber']),
    );
  }

  /// What the hub would receive, minus the send bookkeeping. Used to tell
  /// whether a sent sample changed since it was sent.
  String contentHash() {
    final j = toJson()
      ..remove('sentAt')
      ..remove('sentHash')
      ..remove('carried')
      ..remove('deletedAt')
      ..remove('queuedAtDelete')
      ..remove('hubTouched');
    j['photos'] = [for (final p in photos) {'id': p.id, 'kind': p.kind, 'path': p.path, 'name': p.name}];
    return _fnv(jsonEncode(j));
  }

  bool get isSentAndCurrent => sentAt != null && sentHash == contentHash();
}

/// Stable content hash (FNV-1a). Never String.hashCode, which can change
/// between runs.
String contentHashOf(String s) => _fnv(s);

String _fnv(String s) {
  var h = 0x811c9dc5;
  for (final c in utf8.encode(s)) {
    h ^= c;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16);
}

/// A work date / work session under a project (one work order).
class FieldDay {
  FieldDay({required this.id, required this.date, this.woNumber = '', this.workOrderId, this.contractor = '', this.notes = '', this.notesSentHash, List<FieldSample>? samples, List<FieldSample>? deletedSamples, DateTime? createdAt, this.lastSampleNumber = 0, this.deletedAt, this.notesQueuedAtDelete = false})
      : samples = samples ?? [],
        deletedSamples = deletedSamples ?? [],
        createdAt = createdAt ?? DateTime.now();

  String id;
  DateTime date;
  String woNumber;
  String? workOrderId;
  String contractor;
  String notes;
  String? notesSentHash;
  List<FieldSample> samples;

  /// Recently Deleted: restorable, never sent, hub rows untouched.
  List<FieldSample> deletedSamples;

  DateTime createdAt;

  /// Highest sample number ever used on this day (deleted ones too), so a
  /// number, and its WO-C## field sample ID, is never reused.
  int lastSampleNumber;

  /// Set while the day is in its project's Recently Deleted.
  DateTime? deletedAt;

  /// Day Notes were waiting to send when the day was moved to Recently
  /// Deleted; Restore queues them again.
  bool notesQueuedAtDelete;

  /// 1.0.0+13: a new sample takes the lowest open number. 1.0.0+14: a delete
  /// closes the gap, so a number is taken only by a sample on the day (no
  /// longer held by Recently Deleted or a queued hub delete).
  int get nextSampleNumber => lowestOpenNumber();

  /// Lowest open number, not counting [skip] (the sample being moved).
  int lowestOpenNumber({FieldSample? skip}) {
    final used = <int>{
      for (final s in samples)
        if (!identical(s, skip)) s.number,
    };
    var n = 1;
    while (used.contains(n)) {
      n++;
    }
    return n;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date.toIso8601String(),
        'woNumber': woNumber,
        'workOrderId': workOrderId,
        'contractor': contractor,
        'notes': notes,
        'notesSentHash': notesSentHash,
        'samples': [for (final s in samples) s.toJson()],
        if (deletedSamples.isNotEmpty) 'deletedSamples': [for (final s in deletedSamples) s.toJson()],
        'createdAt': createdAt.toIso8601String(),
        'lastSampleNumber': lastSampleNumber,
        if (deletedAt != null) 'deletedAt': deletedAt!.toIso8601String(),
        if (notesQueuedAtDelete) 'notesQueuedAtDelete': true,
      };

  factory FieldDay.fromJson(Map<String, dynamic> j) => FieldDay(
        id: _s(j['id']),
        date: _dt(j['date']) ?? DateTime.now(),
        woNumber: _s(j['woNumber']),
        workOrderId: j['workOrderId'] as String?,
        contractor: _s(j['contractor']),
        notes: _s(j['notes']),
        notesSentHash: j['notesSentHash'] as String?,
        samples: [for (final s in (j['samples'] as List? ?? const [])) FieldSample.fromJson(Map<String, dynamic>.from(s as Map))],
        deletedSamples: [for (final s in (j['deletedSamples'] as List? ?? const [])) FieldSample.fromJson(Map<String, dynamic>.from(s as Map))],
        createdAt: _dt(j['createdAt']),
        lastSampleNumber: (j['lastSampleNumber'] as num?)?.toInt() ?? 0,
        deletedAt: _dt(j['deletedAt']),
        notesQueuedAtDelete: j['notesQueuedAtDelete'] == true,
      );
}

class FieldProject {
  FieldProject({required this.id, required this.name, this.number = '', this.hubProjectId, List<FieldDay>? days, List<FieldDay>? deletedDays, DateTime? createdAt, this.deletedAt})
      : days = days ?? [],
        deletedDays = deletedDays ?? [],
        createdAt = createdAt ?? DateTime.now();

  String id;
  String name;
  String number;
  String? hubProjectId;
  List<FieldDay> days;

  /// Recently Deleted days (long-press a day): restorable, hub untouched.
  List<FieldDay> deletedDays;
  DateTime createdAt;
  /// Name, or the project number when no name was typed (one is required).
  String get displayName => name.trim().isNotEmpty ? name.trim() : number.trim();
  DateTime? deletedAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'number': number,
        'hubProjectId': hubProjectId,
        'days': [for (final d in days) d.toJson()],
        if (deletedDays.isNotEmpty) 'deletedDays': [for (final d in deletedDays) d.toJson()],
        'createdAt': createdAt.toIso8601String(),
        'deletedAt': deletedAt?.toIso8601String(),
      };

  factory FieldProject.fromJson(Map<String, dynamic> j) => FieldProject(
        id: _s(j['id']),
        name: _s(j['name']),
        number: _s(j['number']),
        hubProjectId: j['hubProjectId'] as String?,
        days: [for (final d in (j['days'] as List? ?? const [])) FieldDay.fromJson(Map<String, dynamic>.from(d as Map))],
        deletedDays: [for (final d in (j['deletedDays'] as List? ?? const [])) FieldDay.fromJson(Map<String, dynamic>.from(d as Map))],
        createdAt: _dt(j['createdAt']),
        deletedAt: _dt(j['deletedAt']),
      );
}

/// 1.0.0+13: a project with no project number (and not from Master) whose day
/// has no Master record yet. It saves on the phone as "Waiting on project";
/// its sends wait in the queue until the project number is in.
bool waitingOnProject(FieldProject p, FieldDay d) => p.number.trim().isEmpty && (p.hubProjectId ?? '').isEmpty && (d.workOrderId ?? '').isEmpty;

/// A real work order is only WO + 1 digit, "-", 2 digits, "-", 5 digits
/// (WO1-26-12345). A zero may stand in for the letter O (W01-26-12345).
/// Anything else (a dispatch number, a project number and date, free text)
/// is not a WO yet and shows as Pending. Soft check only: nothing is blocked.
final _validWo = RegExp(r'^W[O0]\d-\d{2}-\d{5}$', caseSensitive: false);
bool isValidWo(String wo) => _validWo.hasMatch(wo.trim());

/// A valid WO in its one written form: upper case, with the letter O (never
/// a zero) after the W, so w01-26-12345 and WO1-26-12345 are the same WO.
/// Anything that is not a valid WO comes back as typed (trimmed).
String normalizeWo(String wo) {
  final t = wo.trim();
  if (!_validWo.hasMatch(t)) return t;
  final u = t.toUpperCase();
  return 'WO${u.substring(2)}';
}

/// Not a valid WO yet. [projectNumber] is kept so older callers still compile.
bool isPendingWo(String wo, [String projectNumber = '']) => !isValidWo(wo);

/// What the WO field shows: the number, or Pending until a valid one is typed.
/// The stored text is only changed to the one written form (see normalizeWo).
String woShown(String wo, [String projectNumber = '']) => isValidWo(wo) ? normalizeWo(wo) : 'Pending';

/// 1.0.0+16: the cast date/time every output uses. Specimens are cast a few
/// minutes after the sample is taken, so a cast time typed across midnight
/// (the Edit time Date box keeps the old stamp's date) is moved by whole days
/// to the date that puts it within 12 hours of Sampled. 1.0.0+18 (Chris,
/// Dec 16 8:44 AM, "If it's blank you don't alter"): no cast stamp = blank,
/// never filled with the Sampled time.
DateTime? effectiveCastAt(FieldSample s) {
  final cast = s.times[TruckTime.cast];
  final sampled = s.times[TruckTime.sampled];
  if (cast == null) return null;
  if (sampled == null) return cast;
  var c = cast;
  while (c.difference(sampled) > const Duration(hours: 12)) {
    c = DateTime(c.year, c.month, c.day - 1, c.hour, c.minute, c.second, c.millisecond, c.microsecond);
  }
  while (sampled.difference(c) > const Duration(hours: 12)) {
    c = DateTime(c.year, c.month, c.day + 1, c.hour, c.minute, c.second, c.millisecond, c.microsecond);
  }
  return c;
}

/// The WO a sample goes under: its own when typed, else the day's. Empty
/// (Pending) unless it is a valid WO.
String sampleWo(FieldDay d, FieldSample s) {
  final own = s.woNumber.trim();
  final w = own.isNotEmpty ? own : d.woNumber.trim();
  return isValidWo(w) ? normalizeWo(w) : '';
}

/// The day's WO line: each distinct WO its samples go under, Pending when
/// none has one yet.
String dayWoLabel(FieldDay d) {
  if (d.samples.isEmpty) return woShown(d.woNumber);
  final wos = <String>[];
  var pending = false;
  for (final s in d.samples) {
    final w = sampleWo(d, s);
    if (w.isEmpty) {
      pending = true;
    } else if (!wos.contains(w)) {
      wos.add(w);
    }
  }
  if (wos.isEmpty) return 'Pending';
  return [...wos, if (pending) 'Pending'].join(', ');
}

/// On-screen WO line: "WO Pending" until a valid WO is typed, then the
/// number itself so it never reads "WO WO3-26-03708". A list that starts
/// with a valid WO is left as is. Any other non-empty text keeps the
/// "WO " prefix.
String woHeadline(String woOrLabel) {
  final t = woOrLabel.trim();
  if (t.isEmpty) return '';
  if (t == 'Pending' || t.startsWith('Pending')) return 'WO $t';
  if (isValidWo(t.split(',').first.trim())) return t;
  return 'WO $t';
}

/// Day rows and headers: date + project number (12/07/26 · 260347.3).
String dayTitle(FieldProject? p, FieldDay d) => [mdy(d.date), if ((p?.number ?? '').trim().isNotEmpty) p!.number.trim()].join(' · ');

/// 11/28/26
String mdy(DateTime d) =>
    '${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}/${(d.year % 100).toString().padLeft(2, '0')}';

/// 7:42 AM
String hm(DateTime d) {
  var h = d.hour % 12;
  if (h == 0) h = 12;
  return '$h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
}

String isoDay(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
