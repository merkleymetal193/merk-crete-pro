import 'package:flutter/material.dart';

import 'pickup_map_osm.dart';

/// Interactive pickup map (OpenStreetMap on every platform).
class PickupMapTile extends StatelessWidget {
  const PickupMapTile({
    super.key,
    this.lat,
    this.lon,
    required this.onPinMoved,
  });

  final double? lat;
  final double? lon;
  final void Function(double lat, double lon) onPinMoved;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: 280,
        width: double.infinity,
        child: OsmPickupMap(lat: lat, lon: lon, onPinMoved: onPinMoved),
      ),
    );
  }
}
