import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'models.dart';
import 'store.dart';

/// How the Pickup screens (same as MERK Pickup) talk to the rest of Crete Pro:
/// hub send with offline queue, sent marks, and the route highlighter.
class PickupHooks {
  /// The pickup store, set when the app is wired; the day page uses it to
  /// open a pickup for that day (null = no Pickup Request button there).
  PickupStore? store;

  /// Email pressed (after the mail app opened): save to the hub, queue if
  /// offline. Returns a message to show, or null.
  Future<String?> Function(Pickup pickup, Project project, {bool emailed})? onSend;
  bool Function(String pickupId)? isSent;
  Widget Function(Pickup pickup, Project project)? routePage;

  /// A pickup was deleted permanently: remove its hub row (queued offline).
  Future<void> Function(String pickupId)? onPermanentDelete;

  /// The traced route as a PNG for Share (null when nothing traced).
  Future<Uint8List?> Function(Pickup pickup)? routeImage;
}

final pickupHooks = PickupHooks();
