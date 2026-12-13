import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_email_sender/flutter_email_sender.dart';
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

/// 1.0.0+13: one combined pickup map picture: the pin map snapshot on top
/// (the drawn map card when no snapshot was saved) and the traced route
/// snapshot below. Null when the pickup has no location.
Future<Uint8List?> combinedPickupMap(Pickup pickup) async => (await combinedPickupMapParts(pickup))?.$1;

/// The combined picture and whether the route picture is in it.
Future<(Uint8List, bool)?> combinedPickupMapParts(Pickup pickup) async {
  if (!pickup.hasLocation) return null;
  Future<ui.Image?> decode(Uint8List? bytes) async {
    if (bytes == null || bytes.isEmpty) return null;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      return (await codec.getNextFrame()).image;
    } catch (_) {
      return null;
    }
  }

  Uint8List? snap;
  try {
    snap = await pickupHooks.mapImage?.call(pickup);
  } catch (_) {}
  var pin = await decode(snap);
  pin ??= await decode(await renderMapCard(lat: pickup.lat!, lon: pickup.lon!));
  Uint8List? routeBytes;
  try {
    routeBytes = await pickupHooks.routeImage?.call(pickup);
  } catch (_) {}
  final route = await decode(routeBytes);
  if (pin == null) return null;

  const w = 1200.0;
  const pad = 40.0;
  const inner = w - pad * 2;
  TextPainter text(String t, double size, FontWeight weight, Color color) => TextPainter(
        text: TextSpan(text: t, style: TextStyle(fontFamily: 'Inter', fontSize: size, fontWeight: weight, color: color)),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: inner);
  final totals = [
    if (pickup.totalCylinders > 0 || pickup.totalBeams == 0) '${pickup.totalCylinders} cylinders',
    if (pickup.totalBeams > 0) '${pickup.totalBeams} beams',
  ].join(' · ');
  final title = text('Specimen pickup · ${pickup.title}', 40, FontWeight.w700, MerkColors.ink);
  final sub = text('$totals · ${shortDateTime(pickup.date)} · ${pickup.lat!.toStringAsFixed(5)}, ${pickup.lon!.toStringAsFixed(5)}', 26, FontWeight.w500, MerkColors.muted);
  final pinLabel = text('Pickup pin', 32, FontWeight.w700, MerkColors.ink);
  final routeLabel = text('Route', 32, FontWeight.w700, MerkColors.ink);
  double hOf(ui.Image i) => inner * i.height / i.width;
  var h = pad + title.height + 8 + sub.height + 40 + pinLabel.height + 16 + hOf(pin) + pad;
  if (route != null) h += 40 + routeLabel.height + 16 + hOf(route);

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, w, h));
  canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFFF1F5F8));
  var y = pad;
  title.paint(canvas, Offset(pad, y));
  y += title.height + 8;
  sub.paint(canvas, Offset(pad, y));
  y += sub.height + 40;
  void picture(TextPainter label, ui.Image img) {
    label.paint(canvas, Offset(pad, y));
    y += label.height + 16;
    final dst = Rect.fromLTWH(pad, y, inner, hOf(img));
    final r = RRect.fromRectAndRadius(dst, const Radius.circular(24));
    canvas.save();
    canvas.clipRRect(r);
    canvas.drawImageRect(img, Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()), dst, Paint()..filterQuality = FilterQuality.medium);
    canvas.restore();
    canvas.drawRRect(r, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = const Color(0xFFCCD6DE));
    y += dst.height;
  }

  picture(pinLabel, pin);
  if (route != null) {
    y += 40;
    picture(routeLabel, route);
  }
  final image = await recorder.endRecording().toImage(w.toInt(), h.ceil());
  final bd = await image.toByteData(format: ui.ImageByteFormat.png);
  if (bd == null) return null;
  return (bd.buffer.asUint8List(), route != null);
}

/// Opens the mail app (tests swap this out).
Future<bool> Function(Uri uri) pickupLaunchUrl = launchUrl;

/// The pickup's pictures for Email and Share, in order: the drawn map card
/// with the pin, the traced route picture, then every photo.
class PickupAttachment {
  PickupAttachment(this.bytes, this.name, this.mimeType);
  final Uint8List bytes;
  final String name;
  final String mimeType;
}

Future<List<PickupAttachment>> pickupAttachments(Pickup pickup) async {
  final files = <PickupAttachment>[];
  // 1.0.0+13: one combined picture (pin map on top, route below).
  final parts = await combinedPickupMapParts(pickup);
  final combined = parts?.$1;
  if (combined != null) {
    files.add(PickupAttachment(combined, 'pickup-map.png', 'image/png'));
  } else if (pickup.hasLocation) {
    final bytes = await renderMapCard(lat: pickup.lat!, lon: pickup.lon!);
    files.add(PickupAttachment(bytes, 'pickup-map.png', 'image/png'));
  }
  // The route is in the combined picture; on its own only without a pin.
  final route = parts != null && parts.$2 ? null : await pickupHooks.routeImage?.call(pickup);
  if (route != null) {
    files.add(PickupAttachment(route, 'pickup-route.png', 'image/png'));
  }
  for (var i = 0; i < pickup.photos.length; i++) {
    final p = pickup.photos[i];
    final name = p.name.trim().isEmpty ? 'pickup-photo-${i + 1}.jpg' : p.name;
    if (!p.hasBytes) continue;
    files.add(PickupAttachment(Uint8List.fromList(p.bytes!), name, 'image/jpeg'));
  }
  return files;
}

/// One try at the phone's own mail form (iPhone Mail, Android email apps)
/// with the pictures attached. True when that form was used (even if the
/// person then cancelled it). False when it isn't available, so the caller
/// tries the share sheet. Tests swap this out.
typedef NativeEmailCompose = Future<bool> Function({
  required String recipient,
  required String subject,
  required String body,
  required List<PickupAttachment> attachments,
});

NativeEmailCompose pickupNativeEmail = _nativeEmailCompose;

/// Android only: the app's own mail compose (MainActivity), which also puts
/// the dispatch address in the mailto: link so mail apps that ignore
/// EXTRA_EMAIL still fill To. Null when it isn't available, so the caller
/// uses flutter_email_sender as before. Tests swap this out.
typedef AndroidPickupEmail = Future<bool?> Function({
  required String recipient,
  required String subject,
  required String body,
  required List<PickupAttachment> attachments,
});

AndroidPickupEmail pickupAndroidEmail = _androidPickupEmail;

const _androidEmailChannel = MethodChannel('merk.field/pickup_email');

Future<bool?> _androidPickupEmail({
  required String recipient,
  required String subject,
  required String body,
  required List<PickupAttachment> attachments,
}) async {
  if (kIsWeb || !Platform.isAndroid) return null;
  try {
    return await _androidEmailChannel.invokeMethod<bool>('compose', {
      'recipient': recipient,
      'subject': subject,
      'body': body,
      'attachments': [
        for (final a in attachments)
          {'data': a.bytes, 'file_name': a.name, 'mime_type': a.mimeType},
      ],
    });
  } catch (_) {
    return null;
  }
}

Future<bool> _nativeEmailCompose({
  required String recipient,
  required String subject,
  required String body,
  required List<PickupAttachment> attachments,
}) async {
  try {
    final caps = await FlutterEmailSender.getCapabilities();
    // No mail form, or only a mailto: link (iPhone without Apple Mail):
    // that can't carry pictures.
    if (!caps.canSend) return false;
    if (attachments.isNotEmpty && !caps.supportsAttachments) return false;
    await FlutterEmailSender.send(
      Email(
        recipients: [recipient],
        subject: subject,
        body: body,
        attachments: [
          for (final a in attachments)
            EmailAttachment.data(a.bytes, fileName: a.name, mimeType: a.mimeType),
        ],
      ),
    );
    return true;
  } catch (_) {
    return false;
  }
}

/// Opens the share sheet with the same text and pictures as the Share button.
/// Tests swap this out.
typedef PickupShareSheet = Future<void> Function(ShareParams params);
PickupShareSheet pickupShareSheet = _sharePlusSheet;

Future<void> _sharePlusSheet(ShareParams params) => SharePlus.instance.share(params);

/// Email: the phone's own mail form with the dispatch address, subject, text
/// and the pictures (map card, traced route, photos). When that form isn't
/// available, the share sheet with the same text and pictures. Only if the
/// share sheet also fails, the text-only mailto: link as before.
/// Returns true when one of them opened.
Future<bool> emailPickup({
  required BuildContext context,
  required Pickup pickup,
  required Project project,
  required String dispatchEmail,
}) async {
  final text = buildReport(pickup: pickup, project: project);
  final subject = emailSubject(pickup: pickup, project: project);
  final attachments = await pickupAttachments(pickup);

  final android = await pickupAndroidEmail(
    recipient: dispatchEmail,
    subject: subject,
    body: text,
    attachments: attachments,
  );
  if (android != null) {
    // Android: our mail compose ran. If it opened, done; if no mail app
    // could take it, go to the share sheet (not the old compose again).
    if (android) return true;
  } else if (await pickupNativeEmail(
    recipient: dispatchEmail,
    subject: subject,
    body: text,
    attachments: attachments,
  )) {
    return true;
  }

  try {
    await pickupShareSheet(
      ShareParams(
        text: text,
        subject: subject,
        files: attachments.isEmpty
            ? null
            : [
                for (final a in attachments)
                  XFile.fromData(a.bytes, name: a.name, mimeType: a.mimeType),
              ],
      ),
    );
    return true;
  } catch (_) {}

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
  if (attachments.isNotEmpty) {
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
  final attachments = await pickupAttachments(pickup);
  final files = [
    for (final a in attachments)
      XFile.fromData(a.bytes, name: a.name, mimeType: a.mimeType),
  ];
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
