import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

/// Prepared image for the hub `read-ticket` function, which only accepts a
/// single image and rejects payloads over 8 MB.
class PreparedDocument {
  const PreparedDocument({required this.bytes, required this.mime, required this.filename});
  final Uint8List bytes;
  final String mime;
  final String filename;
}

const _maxSide = 2000;
const _quality = 75;
const _maxBytes = 6 * 1024 * 1024;
const _pdfChannel = MethodChannel('merk.field/pdf');

String jpegName(String filename) {
  final base = filename.trim().isEmpty ? 'document' : filename.replaceAll(RegExp(r'\.[A-Za-z0-9]+$'), '');
  return '$base.jpg';
}

/// Turns a photo or PDF into a JPEG well under the hub's 8 MB limit.
/// HEIC becomes JPEG. PDF pages (up to 3) are rasterized and stacked.
Future<PreparedDocument> prepareDocumentForRead({
  required Uint8List bytes,
  required String filename,
  String mime = 'image/jpeg',
  Future<List<Uint8List>> Function(Uint8List pdf)? rasterPdf,
}) async {
  if (bytes.isEmpty) throw StateError('empty');
  final lower = filename.toLowerCase();
  final isPdf = lower.endsWith('.pdf') || mime == 'application/pdf';
  if (isPdf) {
    final pages = rasterPdf != null ? await rasterPdf(bytes) : await rasterPdfPages(bytes);
    if (pages.isEmpty) throw StateError('pdf_failed');
    final stacked = pages.length == 1 ? pages.first : stitchJpegs(pages);
    return PreparedDocument(bytes: await fitJpeg(stacked), mime: 'image/jpeg', filename: jpegName(filename));
  }
  return PreparedDocument(bytes: await rasterAndCompress(bytes), mime: 'image/jpeg', filename: jpegName(filename));
}

/// One image per page, each at full readable size (long side up to 2000 px,
/// about 140-180 dpi for a letter page), so small print on a mix design is
/// not shrunk away. The hub reads one image per call; the app reads each
/// page and merges (page 1 first).
Future<List<PreparedDocument>> prepareDocumentPagesForRead({
  required Uint8List bytes,
  required String filename,
  String mime = 'image/jpeg',
  int maxPages = 4,
  Future<List<Uint8List>> Function(Uint8List pdf)? rasterPdf,
}) async {
  if (bytes.isEmpty) throw StateError('empty');
  final lower = filename.toLowerCase();
  final isPdf = lower.endsWith('.pdf') || mime == 'application/pdf';
  if (!isPdf) {
    return [PreparedDocument(bytes: await rasterAndCompress(bytes), mime: 'image/jpeg', filename: jpegName(filename))];
  }
  final pages = rasterPdf != null ? await rasterPdf(bytes) : await rasterPdfPages(bytes, maxPages: maxPages);
  if (pages.isEmpty) throw StateError('pdf_failed');
  final base = jpegName(filename).replaceAll(RegExp(r'\.jpg$'), '');
  return [
    for (var i = 0; i < pages.length && i < maxPages; i++)
      PreparedDocument(bytes: await fitJpeg(pages[i]), mime: 'image/jpeg', filename: '$base-p${i + 1}.jpg'),
  ];
}

Future<List<Uint8List>> rasterPdfPages(Uint8List bytes, {int maxPages = 3}) async {
  try {
    final raw = await _pdfChannel.invokeMethod<List<dynamic>>('raster', {
      'bytes': bytes,
      'maxPages': maxPages,
    });
    return [for (final e in raw ?? const []) if (e is Uint8List) e];
  } on MissingPluginException {
    throw StateError('pdf_failed');
  } catch (_) {
    throw StateError('pdf_failed');
  }
}

Future<Uint8List> rasterAndCompress(Uint8List bytes) async {
  final fromUi = await _decodeWithUi(bytes);
  if (fromUi != null) return fitJpeg(fromUi);
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw StateError('read_failed');
  return _encodeFitting(decoded);
}

Future<Uint8List> fitJpeg(Uint8List jpegOrImage) async {
  final decoded = img.decodeImage(jpegOrImage);
  if (decoded == null) return rasterAndCompress(jpegOrImage);
  return _encodeFitting(decoded);
}

Uint8List stitchJpegs(List<Uint8List> pages) {
  final images = <img.Image>[];
  for (final page in pages) {
    final d = img.decodeImage(page);
    if (d != null) images.add(d);
  }
  if (images.isEmpty) throw StateError('pdf_failed');
  if (images.length == 1) return Uint8List.fromList(img.encodeJpg(images.first, quality: _quality));
  final width = images.map((i) => i.width).reduce(math.max);
  final height = images.fold<int>(0, (s, i) => s + i.height);
  final out = img.Image(width: width, height: height);
  img.fill(out, color: img.ColorRgb8(255, 255, 255));
  var y = 0;
  for (final page in images) {
    img.compositeImage(out, page, dstX: 0, dstY: y);
    y += page.height;
  }
  return Uint8List.fromList(img.encodeJpg(out, quality: _quality));
}

Future<Uint8List?> _decodeWithUi(Uint8List bytes) async {
  try {
    final probe = await ui.instantiateImageCodec(bytes);
    final first = await probe.getNextFrame();
    final w = first.image.width;
    final h = first.image.height;
    first.image.dispose();
    probe.dispose();
    final longSide = math.max(w, h);
    final scale = longSide > _maxSide ? _maxSide / longSide : 1.0;
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: math.max(1, (w * scale).round()),
      targetHeight: math.max(1, (h * scale).round()),
    );
    final frame = await codec.getNextFrame();
    final bd = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final width = frame.image.width;
    final height = frame.image.height;
    frame.image.dispose();
    codec.dispose();
    if (bd == null) return null;
    final image = img.Image.fromBytes(
      width: width,
      height: height,
      bytes: bd.buffer,
      bytesOffset: bd.offsetInBytes,
      rowStride: width * 4,
      order: img.ChannelOrder.rgba,
    );
    return _encodeFitting(image);
  } catch (_) {
    return null;
  }
}

Uint8List _encodeFitting(img.Image image) {
  var working = image;
  final longSide = math.max(working.width, working.height);
  if (longSide > _maxSide) {
    final scale = _maxSide / longSide;
    working = img.copyResize(
      working,
      width: math.max(1, (working.width * scale).round()),
      height: math.max(1, (working.height * scale).round()),
      interpolation: img.Interpolation.linear,
    );
  }
  var quality = _quality;
  var out = Uint8List.fromList(img.encodeJpg(working, quality: quality));
  while (out.lengthInBytes > _maxBytes && quality > 40) {
    quality -= 15;
    out = Uint8List.fromList(img.encodeJpg(working, quality: quality));
  }
  if (out.lengthInBytes > _maxBytes) {
    working = img.copyResize(
      working,
      width: math.max(1, (working.width * 0.75).round()),
      height: math.max(1, (working.height * 0.75).round()),
      interpolation: img.Interpolation.linear,
    );
    out = Uint8List.fromList(img.encodeJpg(working, quality: 55));
  }
  return out;
}
