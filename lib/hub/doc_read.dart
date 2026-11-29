import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../theme.dart';
import '../widgets/common.dart';
import 'document_image.dart';
import 'ticket_reader.dart';

class PickedDoc {
  const PickedDoc(this.bytes, this.name, this.mime);
  final Uint8List bytes;
  final String name;
  final String mime;
}

/// Take a photo, choose one, or choose a PDF.
Future<PickedDoc?> pickDocument(BuildContext context, {String title = 'Upload'}) async {
  final choice = await showFieldSheet<String>(
    context,
    (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: MerkColors.ink)),
      BigButton('Take photo', icon: Icons.photo_camera_outlined, onPressed: () => Navigator.pop(ctx, 'camera')),
      BigButton('Choose from photos', style: BtnStyle.mint, icon: Icons.photo_outlined, onPressed: () => Navigator.pop(ctx, 'gallery')),
      BigButton('Choose a file (PDF)', style: BtnStyle.outline, icon: Icons.description_outlined, onPressed: () => Navigator.pop(ctx, 'file')),
    ]),
  );
  if (choice == null) return null;
  try {
    if (choice == 'file') {
      final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'heic', 'heif', 'webp']);
      if (files.isEmpty) return null;
      final f = files.first;
      final b = await f.readAsBytes();
      final pdf = f.name.toLowerCase().endsWith('.pdf');
      return PickedDoc(b, f.name, pdf ? 'application/pdf' : 'image/jpeg');
    }
    final x = await ImagePicker().pickImage(source: choice == 'camera' ? ImageSource.camera : ImageSource.gallery, imageQuality: 90, maxWidth: 2600);
    if (x == null) return null;
    return PickedDoc(await x.readAsBytes(), x.name, 'image/jpeg');
  } catch (_) {
    return null;
  }
}

/// Merge per-page reads: page 1 wins for single fields, later pages fill
/// what it missed. Material and admixture lists are joined across pages (a
/// table can run onto page 2); an identical line repeated on a later page is
/// kept once. Other top-level keys are kept too.
Map<String, dynamic> mergeReads(List<Map<String, dynamic>> pages) {
  if (pages.length == 1) return pages.first;
  final out = <String, dynamic>{};
  final fields = <String, dynamic>{};
  final materials = <dynamic>[];
  final admixtures = <dynamic>[];
  final seen = <String>{};
  void addAll(List<dynamic> into, String tag, Object? list) {
    if (list is! List) return;
    for (final m in list) {
      if (seen.add('$tag|${jsonEncode(m)}')) into.add(m);
    }
  }

  for (final r in pages) {
    readFields(r).forEach((k, v) {
      if (v == null || (v is String && (v.trim().isEmpty || v.trim().toLowerCase() == 'null'))) return;
      fields.putIfAbsent(k, () => v);
    });
    addAll(materials, 'm', r['materials']);
    addAll(admixtures, 'a', r['admixtures']);
    r.forEach((k, v) {
      if (k == 'fields' || k == 'materials' || k == 'admixtures') return;
      if (v != null) out.putIfAbsent(k, () => v);
    });
  }
  return {...out, 'kind': pages.isEmpty ? null : pages.first['kind'], 'fields': fields, 'materials': materials, 'admixtures': admixtures};
}

/// Prepares the picture(s) and reads them through the hub. Returns the read
/// and the first page JPEG (kept as the sample/mix photo).
Future<(Map<String, dynamic>, Uint8List)> readDocument(PickedDoc doc, {required String kind, TicketReader? reader}) async {
  final pages = await prepareDocumentPagesForRead(bytes: doc.bytes, filename: doc.name, mime: doc.mime);
  final r = reader ?? TicketReader();
  final reads = <Map<String, dynamic>>[];
  for (final p in pages) {
    reads.add(await r.read(bytes: p.bytes, mime: p.mime, filename: p.filename, kind: kind));
  }
  return (mergeReads(reads), pages.first.bytes);
}
