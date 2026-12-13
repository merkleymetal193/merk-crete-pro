import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

/// 1.0.0+13: on an iPhone set to approximate location, ask for precise
/// location for this use (Info.plist purpose key TestLocation) before the
/// GPS read. Android already has fine location. Never stops the GPS read.
/// Tests swap this out.
Future<void> Function() requestPreciseLocation = _requestPreciseLocation;

Future<void> _requestPreciseLocation() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
  try {
    final accuracy = await Geolocator.getLocationAccuracy();
    if (accuracy == LocationAccuracyStatus.reduced) {
      await Geolocator.requestTemporaryFullAccuracy(purposeKey: 'TestLocation');
    }
  } catch (_) {
    // Keep going with the GPS read as before.
  }
}
