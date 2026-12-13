import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show Uint8List;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' hide Path;

import 'precise_location.dart';

/// Street map with a draggable pin, pinch and button zoom, and recenter.
class OsmPickupMap extends StatefulWidget {
  const OsmPickupMap({
    super.key,
    this.lat,
    this.lon,
    required this.onPinMoved,
    this.onSnapshot,
    this.tileProvider,
  });

  final double? lat;
  final double? lon;
  final void Function(double lat, double lon) onPinMoved;

  /// 1.0.0+13: called with the map and its pin as a PNG each time the pin is
  /// set, after the map tiles have loaded.
  final void Function(Uint8List png)? onSnapshot;

  /// Tests supply their own tiles; null is the normal map server.
  final TileProvider? tileProvider;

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

  LatLng get _center => _hasPin ? LatLng(widget.lat!, widget.lon!) : _usCenter;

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

  /// 1.0.0+13: the map (with its pin, without the buttons) for the snapshot.
  final _snapKey = GlobalKey();
  /// The tiles on screen right now: a tile is in here from the moment it is
  /// drawn until it is removed from the map (pruned, or off screen).
  final Set<TileImage> _onScreen = {};

  /// Tiles that already have our one listener (never two on one tile).
  final Set<TileImage> _watched = {};
  int _snapGen = 0;
  bool _snapPending = false;
  bool _checkQueued = false;

  /// Snapshot the map once its tiles have loaded. Zero tiles is not ready,
  /// and a map is saved only when every tile on screen loaded, so a good
  /// snapshot is never replaced by a blank or partly grey one.
  void _snapshotWhenLoaded() {
    if (widget.onSnapshot == null || !_hasPin) return;
    _snapGen++;
    _snapPending = true;
    _queueCheck();
  }

  void _queueCheck() {
    if (_checkQueued || !_snapPending) return;
    _checkQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkQueued = false;
      _checkTiles(_snapGen);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// One listener per tile: any change on it asks for another check.
  void _watch(TileImage t) {
    if (_watched.add(t)) t.addListener(_queueCheck);
  }

  void _checkTiles(int gen) {
    if (!mounted || gen != _snapGen || !_snapPending) return;
    if (_onScreen.isEmpty) return; // no tiles drawn yet: not ready; a new tile asks again
    if (_onScreen.any((t) => !t.readyToDisplay)) return; // tile listeners ask again
    // All-or-nothing: every tile on screen must have loaded. Any tile on
    // screen that failed (partly grey map) is never saved: the old picture or
    // the drawn card stays. Tiles no longer on screen do not count.
    if (_onScreen.any((t) => t.loadError || t.imageInfo == null)) {
      _snapPending = false;
      return;
    }
    _snapPending = false;
    _capture(gen);
  }

  void _tileShown(TileImage t) {
    _onScreen.add(t);
    _watch(t);
    _queueCheck();
  }

  void _tileGone(TileImage t) {
    _onScreen.remove(t);
    _queueCheck();
  }

  Future<void> _capture(int gen) async {
    try {
      final b = _snapKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (b == null) return;
      final img = await b.toImage(pixelRatio: 2);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      if (data == null || gen != _snapGen) return;
      widget.onSnapshot?.call(data.buffer.asUint8List());
    } catch (_) {
      // No snapshot: the drawn map card is used instead.
    }
  }

  @override
  void didUpdateWidget(covariant OsmPickupMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.lat != widget.lat || oldWidget.lon != widget.lon) && _hasPin) {
      _snapshotWhenLoaded();
    }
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
    for (final t in _watched) {
      t.removeListener(_queueCheck);
    }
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
      // 1.0.0+13: iPhone set to approximate location: ask for precise first.
      await requestPreciseLocation();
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
        RepaintBoundary(
          key: _snapKey,
          child: FlutterMap(
            mapController: _controller,
            options: MapOptions(
              initialCenter: _center,
              initialZoom: _zoom,
              minZoom: _minZoom,
              maxZoom: _maxZoom,
              interactionOptions: InteractionOptions(flags: _flags),
              onMapReady: () {
                _mapReady = true;
                // 1.0.0+13: a pin already set gets its snapshot too.
                if (_hasPin) _snapshotWhenLoaded();
              },
              onLongPress: (tap, point) => _save(point),
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.merkleymetal.merk_crete_pro',
                maxZoom: 19,
                tileProvider: widget.tileProvider,
                tileBuilder: (context, tile, image) {
                  // 1.0.0+13: tells the snapshot which tiles are on screen.
                  return _TileProbe(key: ObjectKey(image), image: image, owner: this, child: tile);
                },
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
        ),
        Positioned(
          top: 8,
          right: 8,
          child: Column(
            children: [
              _MapControlButton(icon: Icons.add, onPressed: () => _zoomBy(1)),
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

/// Reports a map tile as on screen while it is in the widget tree, and as gone
/// when flutter_map removes it (pruned, or past the edge).
class _TileProbe extends StatefulWidget {
  const _TileProbe({super.key, required this.image, required this.owner, required this.child});
  final TileImage image;
  final _OsmPickupMapState owner;
  final Widget child;

  @override
  State<_TileProbe> createState() => _TileProbeState();
}

class _TileProbeState extends State<_TileProbe> {
  @override
  void initState() {
    super.initState();
    widget.owner._tileShown(widget.image);
  }

  @override
  void dispose() {
    widget.owner._tileGone(widget.image);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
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
    canvas.drawCircle(Offset(px, py - 6), 7, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
