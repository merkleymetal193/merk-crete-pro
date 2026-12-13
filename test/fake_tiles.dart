// Fake map tiles for widget tests: no network. Each tile can be held back
// (gate), made to fail, or load at once.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

class FakeTiles extends TileProvider {
  FakeTiles({this.gate, this.gateIf, this.failAll = false, this.failIf});

  /// Tiles wait for this to complete (all tiles, or those where [gateIf] is true).
  Completer<void>? gate;
  bool Function(TileCoordinates c)? gateIf;

  /// Fail every tile / the tiles where [failIf] is true. Read when the tile
  /// loads, so it can be switched while the test runs (offline, back online).
  bool failAll;
  bool Function(TileCoordinates c)? failIf;

  int loaded = 0;
  int failed = 0;

  /// One tile picture, made once with [makeTileInfo] in the test.
  static ImageInfo? info;

  static Future<ImageInfo> makeTileInfo() async {
    final rec = ui.PictureRecorder();
    Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 256, 256), Paint()..color = const Color(0xFF88AA66));
    return ImageInfo(image: await rec.endRecording().toImage(256, 256));
  }

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) => _FakeTileImage(this, coordinates);
}

class _FakeTileImage extends ImageProvider<_FakeTileImage> {
  _FakeTileImage(this.p, this.c);
  final FakeTiles p;
  final TileCoordinates c;

  @override
  Future<_FakeTileImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_FakeTileImage key, ImageDecoderCallback decode) {
    return OneFrameImageStreamCompleter(() async {
      if (p.gate != null && (p.gateIf == null || p.gateIf!(c))) await p.gate!.future;
      if (p.failAll || (p.failIf?.call(c) ?? false)) {
        p.failed++;
        throw StateError('tile server down');
      }
      p.loaded++;
      return FakeTiles.info!.clone();
    }());
  }
}
