import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';

import '../pickup/models.dart' as pk;
import '../route_clean.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/common.dart';

const traceColor = Color(0x73BD0051); // semi-transparent pink
const cleanColor = Color(0xCCBD0051);

/// Pickup route highlighter: trace with a finger, then Clean up line.
/// Replaces the old GPS Record Route (no GPS needed for the line).
class RouteScreen extends StatefulWidget {
  const RouteScreen({super.key, required this.store, required this.pickup, required this.project, this.showTiles = true, this.documentsDir});
  final FieldStore store;
  final pk.Pickup pickup;
  final pk.Project project;
  final bool showTiles;
  final Directory? documentsDir;

  @override
  State<RouteScreen> createState() => _RouteScreenState();
}

class _RouteScreenState extends State<RouteScreen> {
  final List<LatLng> _raw = [];
  List<LatLng> _clean = [];
  final _cleanKey = GlobalKey();

  LatLng get _center => widget.pickup.hasLocation ? LatLng(widget.pickup.lat!, widget.pickup.lon!) : const LatLng(34.05, -118.25);

  @override
  void initState() {
    super.initState();
    final saved = widget.store.pickupRoutes[widget.pickup.id];
    if (saved != null) _clean = [for (final p in saved) LatLng(p[0], p[1])];
  }

  Future<void> _cleanUp(MapCamera cam) async {
    if (_raw.length < 2) {
      toast(context, 'Trace the route with your finger first.');
      return;
    }
    final pts = [for (final p in _raw) cam.latLngToScreenOffset(p)].map((o) => math.Point(o.dx, o.dy)).toList();
    final cleaned = cleanUpLine(pts);
    setState(() => _clean = [for (final p in cleaned) cam.screenOffsetToLatLng(Offset(p.x, p.y))]);
    _cleanedRaw = true;
    widget.store.pickupRoutes[widget.pickup.id] = [for (final p in _clean) [p.latitude, p.longitude]];
    await widget.store.changed();
    WidgetsBinding.instance.addPostFrameCallback((_) => _saveImage());
  }

  Future<void> _saveImage() async {
    try {
      final b = _cleanKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (b == null) return;
      final img = await b.toImage(pixelRatio: 2);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return;
      final dir = widget.documentsDir ?? await getApplicationDocumentsDirectory();
      await File('${dir.path}/route_${widget.pickup.id}.png').writeAsBytes(data.buffer.asUint8List(), flush: true);
    } catch (_) {}
  }

  Widget _map({required List<LatLng> line, required Color color, required double width, bool drawable = false, Key? key}) {
    return ClipRRect(
      key: key,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        height: 160,
        decoration: BoxDecoration(color: const Color(0xFFE8EEF2), border: Border.all(color: MerkColors.outline, width: 1.5), borderRadius: BorderRadius.circular(16)),
        child: FlutterMap(
          options: MapOptions(initialCenter: _center, initialZoom: 17, interactionOptions: const InteractionOptions(flags: InteractiveFlag.none)),
          children: [
            if (widget.showTiles)
              TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.merkleymetal.merkCretePro', maxNativeZoom: 19),
            if (widget.pickup.hasLocation)
              MarkerLayer(markers: [
                Marker(point: _center, width: 18, height: 18, child: Container(decoration: BoxDecoration(color: MerkColors.fail, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3)))),
              ]),
            if (line.length > 1)
              PolylineLayer(polylines: [Polyline(points: line, color: color, strokeWidth: width, strokeCap: StrokeCap.round, strokeJoin: StrokeJoin.round)]),
            if (drawable)
              _TraceInput(
                onStart: () {
                  // A new trace after Clean up starts over.
                  if (_cleanedRaw) {
                    _raw.clear();
                    _cleanedRaw = false;
                  }
                },
                onPoint: (p) => setState(() => _raw.add(p)),
                onCamera: (c) => _cam = c,
              ),
          ],
        ),
      ),
    );
  }

  MapCamera? _cam;
  bool _cleanedRaw = false;

  @override
  Widget build(BuildContext context) {
    return FieldPage(children: [
      TopBar(title: 'Pickup route', subtitle: '${widget.project.name} · ${widget.pickup.title}'),
      const SectionTitle('Your trace'),
      _map(line: _raw, color: traceColor, width: 10, drawable: true, key: const ValueKey('trace-map')),
      const Muted('Draw the route with your finger. Semi-transparent pink.'),
      BigButton('Clean up line', key: const ValueKey('clean-line'), style: BtnStyle.mint, onPressed: () {
        final c = _cam;
        if (c != null) _cleanUp(c);
      }),
      const SectionTitle('After clean up'),
      RepaintBoundary(key: _cleanKey, child: _map(line: _clean, color: cleanColor, width: 8)),
      const Muted('Curves rounded, straight parts cleaned up. No GPS needed.'),
    ]);
  }
}

class _TraceInput extends StatelessWidget {
  const _TraceInput({required this.onStart, required this.onPoint, required this.onCamera});
  final VoidCallback onStart;
  final ValueChanged<LatLng> onPoint;
  final ValueChanged<MapCamera> onCamera;

  @override
  Widget build(BuildContext context) {
    final cam = MapCamera.of(context);
    onCamera(cam);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (d) {
        onStart();
        onPoint(cam.screenOffsetToLatLng(d.localPosition));
      },
      onPanUpdate: (d) => onPoint(cam.screenOffsetToLatLng(d.localPosition)),
      child: const SizedBox.expand(),
    );
  }
}
