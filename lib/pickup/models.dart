import 'dart:convert';
enum SpecimenType { cylinders, beams }

extension SpecimenTypeLabel on SpecimenType {
  String get label => this == SpecimenType.cylinders ? 'cylinders' : 'beams';
  String get singular => this == SpecimenType.cylinders ? 'cylinder' : 'beam';
  String get title => this == SpecimenType.cylinders ? 'Cylinders' : 'Beams';
}

class Sample {
  Sample({
    required this.id,
    this.mixId = '',
    this.type = SpecimenType.cylinders,
    this.sets,
    this.perSet,
    this.castAt,
    this.testId = '',
    this.setId = '',
  });

  String id;
  String mixId;
  SpecimenType type;
  int? sets;
  int? perSet;
  DateTime? castAt;

  /// Set when this sample came from a test on a day (the test's id) and the
  /// set ID shown for it (the field sample ID). Empty on home-screen pickups.
  String testId;
  String setId;

  int get total {
    if (sets == null || perSet == null) return 0;
    return sets! * perSet!;
  }

  Sample copy() => Sample(
    id: id,
    mixId: mixId,
    type: type,
    sets: sets,
    perSet: perSet,
    castAt: castAt,
    testId: testId,
    setId: setId,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'mixId': mixId,
    'type': type.name,
    'sets': sets,
    'perSet': perSet,
    'castAt': castAt?.toIso8601String(),
    if (testId.isNotEmpty) 'testId': testId,
    if (setId.isNotEmpty) 'setId': setId,
  };

  factory Sample.fromJson(Map<String, dynamic> j) => Sample(
    id: j['id'] as String,
    mixId: (j['mixId'] as String?) ?? '',
    type: (j['type'] == 'beams') ? SpecimenType.beams : SpecimenType.cylinders,
    sets: j['sets'] as int?,
    perSet: j['perSet'] as int?,
    castAt: j['castAt'] == null ? null : DateTime.parse(j['castAt'] as String),
    testId: (j['testId'] as String?) ?? '',
    setId: (j['setId'] as String?) ?? '',
  );
}

List<int>? photoBytesFromJson(Object? v) {
  if (v == null) return null;
  if (v is String && v.isNotEmpty) return base64Decode(v);
  if (v is List) return List<int>.from(v);
  return null;
}

class PickupPhoto {
  PickupPhoto({
    required this.id,
    this.bytes,
    this.relativePath,
    this.name = 'photo.jpg',
  });
  String id;
  /// In-memory cache for display and portable backups. Not written to pickup.json.
  List<int>? bytes;
  /// Path relative to the app documents directory, e.g. `pickup_photos/<id>.jpg`.
  String? relativePath;
  String name;

  bool get hasBytes => bytes != null && bytes!.isNotEmpty;

  Map<String, dynamic> toJson({bool includeBytes = false}) => {
    'id': id,
    'name': name,
    if (relativePath != null) 'path': relativePath,
    if (includeBytes && hasBytes) 'bytes': base64Encode(bytes!),
  };

  factory PickupPhoto.fromJson(Map<String, dynamic> j) => PickupPhoto(
    id: j['id'] as String,
    name: (j['name'] as String?) ?? 'photo.jpg',
    bytes: photoBytesFromJson(j['bytes']),
    relativePath: (j['path'] ?? j['relativePath'] ?? j['relative_path']) as String?,
  );
}

class Project {
  Project({
    required this.id,
    required this.name,
    this.number = '',
    this.deletedAt,
    this.isSample = false,
  });

  String id;
  String name;
  String number;
  DateTime? deletedAt;
  bool isSample;

  bool get isDeleted => deletedAt != null;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'number': number,
    'deletedAt': deletedAt?.toIso8601String(),
    'isSample': isSample,
  };

  factory Project.fromJson(Map<String, dynamic> j) => Project(
    id: j['id'] as String,
    name: j['name'] as String,
    number: (j['number'] as String?) ?? '',
    deletedAt: j['deletedAt'] == null
        ? null
        : DateTime.parse(j['deletedAt'] as String),
    isSample: j['isSample'] as bool? ?? false,
  );
}

class Pickup {
  Pickup({
    required this.id,
    required this.projectId,
    required this.title,
    this.jobSite = '',
    this.workOrder = '',
    DateTime? date,
    this.lat,
    this.lon,
    this.instructions = '',
    List<Sample>? samples,
    List<PickupPhoto>? photos,
    DateTime? createdAt,
    this.deletedAt,
    this.isSample = false,
    this.dayId = '',
  }) : date = date ?? DateTime.now(),
       samples = samples ?? [Sample(id: 's1')],
       photos = photos ?? [],
       createdAt = createdAt ?? DateTime.now();

  String id;
  String projectId;
  String title;
  String jobSite;
  String workOrder;
  DateTime date;
  double? lat;
  double? lon;
  String instructions;
  List<Sample> samples;
  List<PickupPhoto> photos;
  DateTime createdAt;
  DateTime? deletedAt;
  bool isSample;

  /// The tested day (Crete Pro day id) this pickup was opened from. Empty
  /// for a pickup started on the Pickup home screen.
  String dayId;

  bool get isDeleted => deletedAt != null;
  bool get hasLocation => lat != null && lon != null;

  int totalFor(SpecimenType type) => samples
      .where((s) => s.type == type)
      .fold(0, (sum, s) => sum + s.total);

  int get totalCylinders => totalFor(SpecimenType.cylinders);
  int get totalBeams => totalFor(SpecimenType.beams);
  int get totalSpecimens => totalCylinders + totalBeams;

  Map<String, dynamic> toJson({bool includeBytes = false}) => {
    'id': id,
    'projectId': projectId,
    'title': title,
    'jobSite': jobSite,
    'workOrder': workOrder,
    'date': date.toIso8601String(),
    'lat': lat,
    'lon': lon,
    'instructions': instructions,
    'samples': samples.map((s) => s.toJson()).toList(),
    'photos': photos.map((p) => p.toJson(includeBytes: includeBytes)).toList(),
    'createdAt': createdAt.toIso8601String(),
    'deletedAt': deletedAt?.toIso8601String(),
    'isSample': isSample,
    if (dayId.isNotEmpty) 'dayId': dayId,
  };

  factory Pickup.fromJson(Map<String, dynamic> j) => Pickup(
    id: j['id'] as String,
    projectId: j['projectId'] as String,
    title: j['title'] as String,
    jobSite: (j['jobSite'] as String?) ?? '',
    workOrder: (j['workOrder'] as String?) ?? '',
    date: DateTime.parse(j['date'] as String),
    lat: (j['lat'] as num?)?.toDouble(),
    lon: (j['lon'] as num?)?.toDouble(),
    instructions: (j['instructions'] as String?) ?? '',
    samples: [
      for (final s in (j['samples'] as List? ?? []))
        Sample.fromJson(Map<String, dynamic>.from(s as Map)),
    ],
    photos: [
      for (final p in (j['photos'] as List? ?? []))
        PickupPhoto.fromJson(Map<String, dynamic>.from(p as Map)),
    ],
    createdAt: j['createdAt'] == null
        ? DateTime.now()
        : DateTime.parse(j['createdAt'] as String),
    deletedAt: j['deletedAt'] == null
        ? null
        : DateTime.parse(j['deletedAt'] as String),
    isSample: j['isSample'] as bool? ?? false,
    dayId: (j['dayId'] as String?) ?? '',
  );
}

class AppSettings {
  AppSettings({this.dispatchEmail = ''});
  String dispatchEmail;

  Map<String, dynamic> toJson() => {'dispatchEmail': dispatchEmail};
  factory AppSettings.fromJson(Map<String, dynamic> j) =>
      AppSettings(dispatchEmail: (j['dispatchEmail'] as String?) ?? '');
}

/// 11/13/26
String shortDate(DateTime d) {
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  final y = (d.year % 100).toString().padLeft(2, '0');
  return '$m/$day/$y';
}

/// 11/13/26 8:49 AM — 12-hour time, no seconds.
String shortDateTime(DateTime d) {
  var h = d.hour;
  final am = h < 12;
  h = h % 12;
  if (h == 0) h = 12;
  final min = d.minute.toString().padLeft(2, '0');
  return '${shortDate(d)} $h:$min ${am ? 'AM' : 'PM'}';
}

String newId() =>
    DateTime.now().microsecondsSinceEpoch.toRadixString(16) +
    (DateTime.now().millisecondsSinceEpoch % 997).toString();

/// The seeded wildlife-bridge pickup used as clearly-marked sample data.
Pickup sampleWildlifePickup() {
  return Pickup(
    id: 'sample-pickup-1',
    projectId: 'sample-wildlife',
    title: 'Pickup 1',
    jobSite: 'wild life bridge',
    workOrder: 'W01-26-28998',
    date: DateTime(2026, 11, 13),
    lat: 34.138121548712,
    lon: -118.72992671012179,
    instructions:
        'Exit 101 to Agoura Hills Rd. After the bridge, first metal pole on the right. Cylinders are in the box on the pole platform.',
    samples: [
      Sample(
        id: 'sample-s1',
        mixId: 'SC0339610A',
        type: SpecimenType.cylinders,
        sets: 2,
        perSet: 4,
        castAt: DateTime(2026, 11, 13, 8, 49),
      ),
    ],
    createdAt: DateTime(2026, 11, 13, 9, 0),
    isSample: true,
  );
}

Project sampleWildlifeProject() => Project(
  id: 'sample-wildlife',
  name: 'wildlife bridge',
  number: '250870.1',
  isSample: true,
);
