import 'package:flutter/foundation.dart' show Uint8List;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' show TileProvider;

import 'pickup_map_osm.dart';

/// Interactive pickup map (OpenStreetMap on every platform).
class PickupMapTile extends StatelessWidget {
  const PickupMapTile({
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

  /// 1.0.0+13: the map with its pin as a PNG, once its tiles have loaded.
  final void Function(Uint8List png)? onSnapshot;

  /// Tests supply their own tiles; null is the normal map server.
  final TileProvider? tileProvider;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: 280,
        width: double.infinity,
        child: OsmPickupMap(lat: lat, lon: lon, onPinMoved: onPinMoved, onSnapshot: onSnapshot, tileProvider: tileProvider),
      ),
    );
  }
}
