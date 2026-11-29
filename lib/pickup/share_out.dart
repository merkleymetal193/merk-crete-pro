import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'hooks.dart';
import 'models.dart';
import 'report.dart';
import 'theme.dart';

Future<Uint8List> renderMapCard({required double lat, required double lon}) async {
  const w = 800.0;
  const h = 500.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, w, h));

  final bg = Paint()..color = const Color(0xFFD5E4DA);
  canvas.drawRect(const Rect.fromLTWH(0, 0, w, h), bg);

  final hill = Path()
    ..moveTo(0, 340)
    ..cubicTo(140, 260, 280, 300, 420, 250)
    ..cubicTo(560, 210, 680, 280, 800, 240)
    ..lineTo(800, 500)
    ..lineTo(0, 500)
    ..close();
  canvas.drawPath(hill, Paint()..color = const Color(0xFFC3D6C8));

  final road = Path()
    ..moveTo(-20, 300)
    ..cubicTo(200, 270, 400, 350, 800, 310);
  canvas.drawPath(
    road,
    Paint()
      ..color = const Color(0xFFEEF1EE)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 28
      ..strokeCap = StrokeCap.round,
  );

  // Red pin
  const px = 430.0;
  const py = 220.0;
  final pinPath = Path()
    ..moveTo(px, py + 70)
    ..cubicTo(px + 40, py + 20, px + 40, py - 10, px, py - 30)
    ..cubicTo(px - 40, py - 10, px - 40, py + 20, px, py + 70)
    ..close();
  canvas.drawPath(pinPath, Paint()..color = const Color(0xFFE53935));
  canvas.drawCircle(const Offset(px, py - 8), 16, Paint()..color = Colors.white);

  final title = TextPainter(
    text: const TextSpan(
      text: 'Specimen pickup',
      style: TextStyle(
        fontFamily: 'Inter',
        fontSize: 28,
        fontWeight: FontWeight.w700,
        color: MerkColors.ink,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: w - 40);
  title.paint(canvas, const Offset(24, 20));

  final latS = lat.toStringAsFixed(5);
  final lonS = lon.toStringAsFixed(5);
  final coords = TextPainter(
    text: TextSpan(
      text: '$latS, $lonS',
      style: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 22,
        fontWeight: FontWeight.w500,
        color: MerkColors.ink,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: w - 40);
  coords.paint(canvas, const Offset(24, 58));

  final picture = recorder.endRecording();
  final image = await picture.toImage(w.toInt(), h.toInt());
  final bd = await image.toByteData(format: ui.ImageByteFormat.png);
  return bd!.buffer.asUint8List();
}

/// Opens the mail app (tests swap this out).
Future<bool> Function(Uri uri) pickupLaunchUrl = launchUrl;

/// Returns true when the mail app opened.
Future<bool> emailPickup({
  required BuildContext context,
  required Pickup pickup,
  required Project project,
  required String dispatchEmail,
}) async {
  final text = buildReport(pickup: pickup, project: project);
  final subject = emailSubject(pickup: pickup, project: project);
  final uri = Uri(
    scheme: 'mailto',
    path: dispatchEmail,
    query: _encodeQuery({'subject': subject, 'body': text}),
  );
  try {
    await pickupLaunchUrl(uri);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open email. Try Share instead.')),
      );
    }
    return false;
  }
  if (pickup.hasLocation || pickup.photos.isNotEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'The request text is in the email. Use Share if you also need the map picture or photos attached.',
          ),
        ),
      );
    }
  }
  return true;
}

Future<void> sharePickup({
  required BuildContext context,
  required Pickup pickup,
  required Project project,
}) async {
  final text = buildReport(pickup: pickup, project: project);
  final subject = emailSubject(pickup: pickup, project: project);
  final files = <XFile>[];
  if (pickup.hasLocation) {
    final bytes = await renderMapCard(lat: pickup.lat!, lon: pickup.lon!);
    files.add(
      XFile.fromData(bytes, name: 'pickup-map.png', mimeType: 'image/png'),
    );
  }
  final route = await pickupHooks.routeImage?.call(pickup);
  if (route != null) {
    files.add(XFile.fromData(route, name: 'pickup-route.png', mimeType: 'image/png'));
  }
  for (var i = 0; i < pickup.photos.length; i++) {
    final p = pickup.photos[i];
    final name = p.name.trim().isEmpty ? 'pickup-photo-${i + 1}.jpg' : p.name;
    if (!p.hasBytes) continue;
    files.add(
      XFile.fromData(
        Uint8List.fromList(p.bytes!),
        name: name,
        mimeType: 'image/jpeg',
      ),
    );
  }
  if (files.isEmpty) {
    await SharePlus.instance.share(ShareParams(text: text, subject: subject));
  } else {
    await SharePlus.instance.share(
      ShareParams(text: text, subject: subject, files: files),
    );
  }
}

String _encodeQuery(Map<String, String> params) {
  return params.entries
      .map(
        (e) =>
            '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}',
      )
      .join('&');
}
