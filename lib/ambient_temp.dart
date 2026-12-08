import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:geolocator/geolocator.dart';

/// Current air temperature (°F, whole degrees as text) at the phone's
/// location right now, from the free Open-Meteo service (no key). Null on
/// any trouble: no signal, no location permission, or a bad answer. Never
/// shows anything itself.
typedef AmbientFetch = Future<String?> Function();

/// Tests swap this out.
AmbientFetch ambientTempNow = _ambientTempNow;

Future<String?> _ambientTempNow() async {
  try {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) return null;
    final pos = await Geolocator.getCurrentPosition().timeout(const Duration(seconds: 15));
    return await fetchAirTempF(pos.latitude, pos.longitude);
  } catch (_) {
    return null;
  }
}

Future<String?> fetchAirTempF(double lat, double lon) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': lat.toStringAsFixed(4),
      'longitude': lon.toStringAsFixed(4),
      'current': 'temperature_2m',
      'temperature_unit': 'fahrenheit',
    });
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
    final res = await req.close().timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) return null;
    final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 8));
    return airTempFromResponse(body);
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// "59" from an Open-Meteo answer, or null.
String? airTempFromResponse(String body) {
  try {
    final j = jsonDecode(body);
    final t = (j is Map && j['current'] is Map) ? (j['current'] as Map)['temperature_2m'] : null;
    if (t is! num) return null;
    return t.round().toString();
  } catch (_) {
    return null;
  }
}
