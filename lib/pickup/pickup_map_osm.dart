import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' hide Path;

/// Street map with a draggable pin, pinch and button zoom, and recenter.
class OsmPickupMap extends StatefulWidget {
  const OsmPickupMap({
    super.key,
    this.lat,
    this.lon,
    required this.onPinMoved,
  });

  final double? lat;
  final double? lon;
  final void Function(double lat, double lon) onPinMoved;

  @override
  State<OsmPickupMap> createState() => _OsmPickupMapState();
}

class _OsmPickupMapState extends State<OsmPickupMap> {
  static const _streetZoom = 16.0;
  static const _wideZoom = 4.0;
  static const _minZoom = 3.0;
  static const _maxZoom = 19.0;
  static const _usCenter = LatLng(39.8283, -98.5795);

  final MapController _controller = MapController();
  bool _mapReady = false;
  bool _draggingPin = false;
  bool _ignoreNextMove = false;
  bool _recentering = false;
  Offset _dragDelta = Offset.zero;

  bool get _hasPin => widget.lat != null && widget.lon != null;

  LatLng get _center =>
      _hasPin ? LatLng(widget.lat!, widget.lon!) : _usCenter;

  double get _zoom => _hasPin ? _streetZoom : _wideZoom;

  // One-finger drag is left to the pickup form's ListView so the inspector
  // can scroll past the map. Zoom is pinch, double-tap, and the + / − buttons;
  // two-finger pinch-move still pans when zoomed in.
  int get _flags => _draggingPin
      ? InteractiveFlag.none
      : InteractiveFlag.all &
          ~InteractiveFlag.rotate &
          ~InteractiveFlag.drag &
          ~InteractiveFlag.flingAnimation;

  @override
  void didUpdateWidget(covariant OsmPickupMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ignoreNextMove) {
      _ignoreNextMove = false;
      return;
    }
    if (oldWidget.lat == widget.lat && oldWidget.lon == widget.lon) return;
    if (_mapReady) {
      _controller.move(_center, _hasPin ? _streetZoom : _wideZoom);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save(LatLng point) {
    _ignoreNextMove = true;
    widget.onPinMoved(point.latitude, point.longitude);
  }

  void _onPinPanEnd() {
    try {
      final camera = _controller.camera;
      final start = camera.latLngToScreenOffset(
        LatLng(widget.lat!, widget.lon!),
      );
      final dropped = camera.screenOffsetToLatLng(start + _dragDelta);
      _save(dropped);
    } finally {
      if (mounted) {
        setState(() {
          _draggingPin = false;
          _dragDelta = Offset.zero;
        });
      } else {
        _draggingPin = false;
        _dragDelta = Offset.zero;
      }
    }
  }

  void _zoomBy(double delta) {
    if (!_mapReady) return;
    final cam = _controller.camera;
    final next = (cam.zoom + delta).clamp(_minZoom, _maxZoom);
    _controller.move(cam.center, next);
  }

  /// Fly the camera to the dropped pin, or to GPS if there is no pin yet.
  /// Does not change the saved latitude or longitude.
  Future<void> _recenter() async {
    if (!_mapReady || _recentering) return;
    if (_hasPin) {
      _controller.move(LatLng(widget.lat!, widget.lon!), _streetZoom);
      return;
    }
    setState(() => _recentering = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return;
      }
      final pos = await Geolocator.getCurrentPosition();
      if (!_mapReady || !mounted) return;
      _controller.move(LatLng(pos.latitude, pos.longitude), _streetZoom);
    } catch (_) {
      // Leave the map where it is if GPS is unavailable.
    } finally {
      if (mounted) setState(() => _recentering = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        FlutterMap(
          mapController: _controller,
          options: MapOptions(
            initialCenter: _center,
            initialZoom: _zoom,
            minZoom: _minZoom,
            maxZoom: _maxZoom,
            interactionOptions: InteractionOptions(flags: _flags),
            onMapReady: () => _mapReady = true,
            onLongPress: (tap, point) => _save(point),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.merkleymetal.merk_crete_pro',
              maxZoom: 19,
            ),
            if (_hasPin)
              MarkerLayer(
                markers: [
                  Marker(
                    point: LatLng(widget.lat!, widget.lon!),
                    width: 48,
                    height: 64,
                    alignment: Alignment.bottomCenter,
                    child: Transform.translate(
                      offset: _dragDelta,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: (_) {
                          setState(() {
                            _draggingPin = true;
                            _dragDelta = Offset.zero;
                          });
                        },
                        onPanUpdate: (details) {
                          setState(() => _dragDelta += details.delta);
                        },
                        onPanEnd: (_) => _onPinPanEnd(),
                        onPanCancel: () {
                          setState(() {
                            _draggingPin = false;
                            _dragDelta = Offset.zero;
                          });
                        },
                        child: const CustomPaint(
                          size: Size(48, 64),
                          painter: _RedPinPainter(),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            const Align(
              alignment: Alignment.bottomLeft,
              child: Padding(
                padding: EdgeInsets.all(4),
                child: DecoratedBox(
                  decoration: BoxDecoration(color: Color(0xCCFFFFFF)),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    child: Text(
                      '© OpenStreetMap contributors',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF333333),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        Positioned(
          top: 8,
          right: 8,
          child: Column(
            children: [
              _MapControlButton(
                icon: Icons.add,
                onPressed: () => _zoomBy(1),
              ),
              const SizedBox(height: 6),
              _MapControlButton(
                icon: Icons.remove,
                onPressed: () => _zoomBy(-1),
              ),
              const SizedBox(height: 12),
              _MapControlButton(
                icon: Icons.my_location,
                onPressed: _recentering ? null : _recenter,
                busy: _recentering,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MapControlButton extends StatelessWidget {
  const _MapControlButton({
    required this.icon,
    required this.onPressed,
    this.busy = false,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 2,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 40,
          height: 40,
          child: busy
              ? const Padding(
                  padding: EdgeInsets.all(10),
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(icon, size: 22, color: const Color(0xFF222222)),
        ),
      ),
    );
  }
}

class _RedPinPainter extends CustomPainter {
  const _RedPinPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final px = size.width / 2;
    final py = size.height * 0.42;
    final pin = ui.Path()
      ..moveTo(px, size.height - 2)
      ..cubicTo(px + 16, py + 8, px + 16, py - 8, px, py - 20)
      ..cubicTo(px - 16, py - 8, px - 16, py + 8, px, size.height - 2)
      ..close();
    canvas.drawPath(pin, Paint()..color = const Color(0xFFE53935));
    canvas.drawCircle(
      Offset(px, py - 6),
      7,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
