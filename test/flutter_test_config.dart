// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _TestPathProvider extends PathProviderPlatform {
  _TestPathProvider() : _root = Directory.systemTemp.createTempSync('crete_paths');

  final Directory _root;

  String _sub(String name) {
    final d = Directory('${_root.path}/$name');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d.path;
  }

  @override
  Future<String?> getTemporaryPath() async => _sub('tmp');
  @override
  Future<String?> getApplicationSupportPath() async => _sub('support');
  @override
  Future<String?> getLibraryPath() async => _sub('library');
  @override
  Future<String?> getApplicationDocumentsPath() async => _sub('docs');
  @override
  Future<String?> getApplicationCachePath() async => _sub('cache');
  @override
  Future<String?> getExternalStoragePath() async => _sub('external');
  @override
  Future<String?> getDownloadsPath() async => _sub('downloads');
}

Future<void> testExecutable(Future<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  PathProviderPlatform.instance = _TestPathProvider();
  await testMain();
}
