import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'hub/field_hub.dart';
import 'pickup/from_day.dart' show refreshPickupCasts;
import 'pickup/hooks.dart';
import 'pickup/models.dart' as pk;
import 'pickup/store.dart';
import 'store.dart';

/// Connects the Pickup screens to Crete Pro's hub send, sent marks and the
/// route highlighter.
void wirePickups(FieldStore store, PickupStore pickups, {Widget Function(pk.Pickup, pk.Project)? routePage, Directory? docs}) {
  store.pickupLookup = (id) {
    final p = pickups.pickupById(id);
    if (p == null) return null;
    final proj = pickups.projectById(p.projectId);
    if (proj == null) return null;
    return (p, proj);
  };
  pickupHooks.store = pickups;
  pickupHooks.isSent = (id) => store.sentPickups.contains(id);
  pickupHooks.onSend = (p, proj, {bool emailed = false}) async {
    final r = await store.sendPickup(p, proj, emailed: emailed);
    if (r.error == null) return null;
    if (r.error!.detail == waitingOnProjectDetail) return waitingOnProjectMessage;
    if (r.error!.reason == SendFail.offline) return 'Saved, will send when signal returns.';
    if (r.error!.reason == SendFail.signIn) return 'Emailed. Sign in to Master in Settings and it will save to the hub too.';
    return r.error!.message;
  };
  pickupHooks.onPermanentDelete = (id) async {
    await store.deletePickupFromHub(id);
  };
  pickupHooks.routePage = routePage;
  pickupHooks.saveMapImage = (p, png) async {
    try {
      final dir = docs ?? await getApplicationDocumentsDirectory();
      await File('${dir.path}/map_${p.id}.png').writeAsBytes(png, flush: true);
    } catch (_) {}
  };
  pickupHooks.mapImage = (p) async {
    try {
      final dir = docs ?? await getApplicationDocumentsDirectory();
      final f = File('${dir.path}/map_${p.id}.png');
      return f.existsSync() ? await f.readAsBytes() : null;
    } catch (_) {
      return null;
    }
  };
  // 1.0.0+18 (Chris, Dec 16 8:48 AM): a pickup saved earlier from a day
  // carries each test's own actual cast date and time.
  for (final p in [...pickups.pickups]) {
    if (p.dayId.isEmpty || p.isDeleted) continue;
    final d = store.findDay(p.dayId)?.day;
    if (d != null && refreshPickupCasts(p, d)) unawaited(pickups.updatePickup(p));
  }
  pickupHooks.routeImage = (p) async {
    try {
      final dir = docs ?? await getApplicationDocumentsDirectory();
      final f = File('${dir.path}/route_${p.id}.png');
      return f.existsSync() ? await f.readAsBytes() : null;
    } catch (_) {
      return null;
    }
  };
}
