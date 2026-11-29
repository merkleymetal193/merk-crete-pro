import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'hooks.dart';
import 'models.dart';

class PickupStore extends ChangeNotifier {
  PickupStore({Directory? documentsDir}) : _documentsDirOverride = documentsDir;

  List<Project> projects = [];
  List<Pickup> pickups = [];
  AppSettings settings = AppSettings();
  bool loaded = false;
  bool _seeded = false;

  /// Set by tests so a simulated restart can share the same folder.
  static Directory? debugDocumentsDir;

  final Directory? _documentsDirOverride;
  Directory? _cachedDocs;

  String? lastSaveError;

  static const storageKey = 'merk_crete_pro_pickup_store_v1';
  static const localFileName = 'crete_pro_pickup.json';
  static const photosFolder = 'pickup_photos';

  List<Project> get activeProjects =>
      projects.where((p) => !p.isDeleted).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  List<Project> get deletedProjects =>
      projects.where((p) => p.isDeleted).toList()
        ..sort((a, b) => b.deletedAt!.compareTo(a.deletedAt!));

  List<Pickup> activePickupsFor(String projectId) =>
      pickups
          .where((p) => p.projectId == projectId && !p.isDeleted)
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  List<Pickup> get deletedPickups =>
      pickups.where((p) => p.isDeleted).toList()
        ..sort((a, b) => b.deletedAt!.compareTo(a.deletedAt!));

  Project? projectById(String id) {
    for (final p in projects) {
      if (p.id == id) return p;
    }
    return null;
  }

  Pickup? pickupById(String id) {
    for (final p in pickups) {
      if (p.id == id) return p;
    }
    return null;
  }

  Directory _cacheDocs(Directory dir) {
    Directory('${dir.path}/$photosFolder').createSync(recursive: true);
    return _cachedDocs = dir;
  }

  Directory? get _knownDocs =>
      _cachedDocs ?? _documentsDirOverride ?? debugDocumentsDir;

  Future<Directory> _docs() async {
    final known = _knownDocs;
    if (known != null) return _cacheDocs(known);
    return _cacheDocs(await getApplicationDocumentsDirectory());
  }

  File _localFile(Directory docs) => File('${docs.path}/$localFileName');

  File _tmpFile(Directory docs) => File('${docs.path}/$localFileName.tmp');

  File _photoFile(Directory docs, String relativePath) {
    final name =
        relativePath.startsWith('/') ? relativePath.split('/').last : relativePath;
    return File('${docs.path}/$name');
  }

  Future<void> load() async {
    final docs = await _docs();
    final file = _localFile(docs);
    final tmp = _tmpFile(docs);
    var decoded = false;
    if (file.existsSync()) {
      decoded = _tryDecode(file.readAsStringSync());
    }
    if (!decoded && tmp.existsSync()) {
      decoded = _tryDecode(tmp.readAsStringSync());
    }
    if (!decoded) {
      await _loadFromPrefs();
    }
    // No demo pickup in Crete Pro.
    _materializeAllPhotos(docs);
    _hydratePhotoBytes(docs);
    _persist(docs);
    await _clearOldPrefs();
    loaded = true;
    notifyListeners();
  }

  bool _tryDecode(String raw) {
    if (raw.isEmpty) return false;
    try {
      _decode(raw);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _loadFromPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) return false;
    return _tryDecode(raw);
  }

  Future<void> _clearOldPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey(storageKey)) {
      await prefs.remove(storageKey);
    }
  }

  void _decode(String raw) {
    final j = jsonDecode(raw) as Map<String, dynamic>;
    projects = [
      for (final p in (j['projects'] as List? ?? []))
        Project.fromJson(Map<String, dynamic>.from(p as Map)),
    ];
    pickups = [
      for (final p in (j['pickups'] as List? ?? []))
        Pickup.fromJson(Map<String, dynamic>.from(p as Map)),
    ];
    settings = j['settings'] == null
        ? AppSettings()
        : AppSettings.fromJson(Map<String, dynamic>.from(j['settings'] as Map));
    _seeded = j['seeded'] as bool? ?? false;
  }

  void _persist(Directory docs) {
    lastSaveError = null;
    final file = _localFile(docs);
    final tmp = _tmpFile(docs);
    final payload = encodeLocal();
    tmp.writeAsStringSync(payload, flush: true);
    try {
      tmp.renameSync(file.path);
    } on FileSystemException {
      if (file.existsSync()) file.deleteSync();
      tmp.renameSync(file.path);
    }
    if (!file.existsSync() || file.readAsStringSync() != payload) {
      lastSaveError = 'Could not save. Try again.';
      throw const FileSystemException('Could not save');
    }
  }

  Future<void> _changed() async {
    try {
      final docs = _knownDocs != null ? _cacheDocs(_knownDocs!) : await _docs();
      _materializeAllPhotos(docs);
      _persist(docs);
      _gcPhotoFiles(docs);
      notifyListeners();
    } catch (_) {
      lastSaveError ??= 'Could not save. Try again.';
      notifyListeners();
    }
  }

  String encodeLocal() => jsonEncode({
        'app': 'merk_pickup',
        'version': 2,
        'projects': projects.map((p) => p.toJson()).toList(),
        'pickups': pickups.map((p) => p.toJson()).toList(),
        'settings': settings.toJson(),
        'seeded': _seeded,
      });

  String encodeBackup() => jsonEncode({
        'app': 'merk_pickup',
        'version': 2,
        'projects': projects.map((p) => p.toJson()).toList(),
        'pickups': pickups.map((p) => p.toJson(includeBytes: true)).toList(),
        'settings': settings.toJson(),
        'seeded': _seeded,
      });

  Future<void> restoreFromBackup(String raw) async {
    final j = jsonDecode(raw);
    if (j is! Map || j['projects'] is! List || j['pickups'] is! List) {
      throw const FormatException('Not a Pickup backup');
    }
    _decode(raw);
    _seeded = true;
    await _changed();
    final docs = await _docs();
    _hydratePhotoBytes(docs);
  }

  void _materializeAllPhotos(Directory docs) {
    for (final pickup in pickups) {
      for (final p in pickup.photos) {
        if (p.bytes == null || p.bytes!.isEmpty) continue;
        if (p.relativePath == null ||
            p.relativePath!.isEmpty ||
            p.relativePath!.startsWith('/')) {
          p.relativePath = '$photosFolder/${p.id}.jpg';
        }
        final file = _photoFile(docs, p.relativePath!);
        if (file.existsSync()) continue;
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(p.bytes!, flush: true);
      }
    }
  }

  void _hydratePhotoBytes(Directory docs) {
    for (final pickup in pickups) {
      for (final p in pickup.photos) {
        if (p.bytes != null || p.relativePath == null || p.relativePath!.isEmpty) {
          continue;
        }
        final file = _photoFile(docs, p.relativePath!);
        if (file.existsSync()) p.bytes = file.readAsBytesSync();
      }
    }
  }

  void _gcPhotoFiles(Directory docs) {
    final keep = <String>{};
    for (final pickup in pickups) {
      for (final p in pickup.photos) {
        final rel = p.relativePath;
        if (rel == null || rel.isEmpty) continue;
        keep.add(_photoFile(docs, rel).path);
      }
    }
    final dir = Directory('${docs.path}/$photosFolder');
    if (!dir.existsSync()) return;
    for (final entity in dir.listSync()) {
      if (entity is File && !keep.contains(entity.path)) {
        entity.deleteSync();
      }
    }
  }

  Future<void> saveSettings() async {
    await _changed();
  }

  Future<Project> addProject({required String name, String number = ''}) async {
    final p = Project(id: newId(), name: name.trim(), number: number.trim());
    projects.add(p);
    await _changed();
    return p;
  }

  Future<void> updateProject(Project project) async {
    final i = projects.indexWhere((p) => p.id == project.id);
    if (i >= 0) projects[i] = project;
    await _changed();
  }

  int nextPickupNumber(String projectId) {
    final re = RegExp(r'^Pickup (\d+)$');
    var maxN = 0;
    for (final p in pickups.where((p) => p.projectId == projectId)) {
      final m = re.firstMatch(p.title);
      if (m != null) {
        final n = int.tryParse(m.group(1)!) ?? 0;
        if (n > maxN) maxN = n;
      }
    }
    return maxN + 1;
  }

  Future<Pickup> addPickup(Project project) async {
    final n = nextPickupNumber(project.id);
    final p = Pickup(
      id: newId(),
      projectId: project.id,
      title: 'Pickup $n',
    );
    pickups.add(p);
    await _changed();
    return p;
  }

  Future<void> updatePickup(Pickup pickup) async {
    final i = pickups.indexWhere((p) => p.id == pickup.id);
    if (i >= 0) pickups[i] = pickup;
    await _changed();
  }

  Future<void> deletePickup(Pickup pickup) async {
    pickup.deletedAt = DateTime.now();
    await _changed();
  }

  Future<void> restorePickup(Pickup pickup) async {
    pickup.deletedAt = null;
    final project = projectById(pickup.projectId);
    if (project != null && project.isDeleted) {
      project.deletedAt = null;
    }
    await _changed();
  }

  Future<void> permanentlyDeletePickup(Pickup pickup) async {
    pickups.removeWhere((p) => p.id == pickup.id);
    await _changed();
    await pickupHooks.onPermanentDelete?.call(pickup.id);
  }

  Future<void> deleteProject(Project project) async {
    final now = DateTime.now();
    project.deletedAt = now;
    for (final p in pickups.where((p) => p.projectId == project.id && !p.isDeleted)) {
      p.deletedAt = now;
    }
    await _changed();
  }

  Future<void> restoreProject(Project project) async {
    project.deletedAt = null;
    for (final p in pickups.where((p) => p.projectId == project.id)) {
      p.deletedAt = null;
    }
    await _changed();
  }

  Future<void> permanentlyDeleteProject(Project project) async {
    final gone = [for (final p in pickups) if (p.projectId == project.id) p.id];
    pickups.removeWhere((p) => p.projectId == project.id);
    projects.removeWhere((p) => p.id == project.id);
    await _changed();
    for (final id in gone) {
      await pickupHooks.onPermanentDelete?.call(id);
    }
  }
}
