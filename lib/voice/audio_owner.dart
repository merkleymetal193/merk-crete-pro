import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The one owner of the iPhone audio session (native side:
/// `MerkAudio` in ios/Runner/AppDelegate.swift).
///
/// While the Compaction & Temps tab is open the session stays set up once
/// (play-and-record) and the route is held for the whole tab, best first:
/// wired headset (3.5 mm adapter / Lightning), USB-C headset, Bluetooth
/// headset (AirPods, one or both, and other HFP headsets), else the phone
/// speaker and mic. So the spoken prompt, the beep and the mic all use the
/// same device and there is no per-capture switch (the old ~4 s gap).
/// Text-to-speech, the beep and speech-to-text never set the session
/// themselves. A headset connected or unplugged mid-tab is picked up by the
/// native side, which calls `routeChanged`.
class AudioOwner extends ChangeNotifier {
  AudioOwner({MethodChannel? channel}) : _channel = channel ?? const MethodChannel('merk.field/audio') {
    try {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'routeChanged') {
          _apply(call.arguments);
          _note('route changed: $route');
        }
        return null;
      });
    } catch (_) {
      // No binding yet (pure Dart tests).
    }
  }

  final MethodChannel _channel;
  int _holders = 0;

  /// Last route the phone reported, e.g. "Bluetooth headset: AirPods",
  /// "Wired headset" or "Phone speaker (no headset)".
  String route = 'Not set';

  /// Prompt, beep and mic are all on a headset (wired, USB or Bluetooth).
  bool headset = false;

  /// "bluetooth", "wired", "usb", "speaker", "earpiece", "a2dp" or "".
  String kind = '';
  String category = '';
  final List<String> log = [];

  bool get isOpen => _holders > 0;

  void _note(String s) {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    final ms = now.millisecond.toString().padLeft(3, '0');
    log.add('$hh:$mm:$ss.$ms $s');
    if (log.length > 50) log.removeAt(0);
  }

  void _apply(Object? r) {
    if (r is Map) {
      route = routeLabel(r);
      headset = r['headset'] == true || r['hfp'] == true;
      kind = '${r['kind'] ?? ''}';
      category = '${r['category'] ?? ''} ${r['mode'] ?? ''}'.trim();
    }
    notifyListeners();
  }

  /// Plain words for the route line on the temps tab.
  static String routeLabel(Map r) {
    final name = '${r['name'] ?? ''}';
    final named = name.isEmpty ? '' : ': $name';
    switch ('${r['kind'] ?? ''}') {
      case 'bluetooth':
        return 'Bluetooth headset$named';
      case 'wired':
        return 'Wired headset';
      case 'usb':
        return 'USB-C headset$named';
      case 'speaker':
        return r['headsetAvailable'] == true ? 'Phone speaker (headset not linked yet)' : 'Phone speaker (no headset)';
      case 'earpiece':
        return 'Phone earpiece';
      case 'a2dp':
        return 'Bluetooth music only$named (mic not linked)';
    }
    // Older native reply without "kind".
    if (r['hfp'] == true) return 'Bluetooth headset$named';
    final out = '${r['output'] ?? ''}';
    if (out.contains('Speaker') || out.isEmpty) return 'Phone speaker';
    if (out.contains('Headphones')) return 'Wired headset';
    return name.isEmpty ? out : name;
  }

  /// Temps tab opened (or a capture is starting). Sets the session up once and
  /// waits (up to 2 s) for a Bluetooth headset link if one is connected.
  Future<void> open() async {
    _holders++;
    if (_holders > 1) return;
    await ensureReady();
  }

  /// Re-checks the session before a prompt. Cheap when nothing changed; puts
  /// it back if another part of iOS (or a plugin) turned it off.
  Future<void> ensureReady() async {
    try {
      _note('ready?');
      _apply(await _channel.invokeMethod<Object?>('open'));
      _note('route $route');
    } on MissingPluginException {
      route = 'No audio control on this device';
      notifyListeners();
    } catch (e) {
      _note('open failed $e');
    }
  }

  /// Short beep through the current route; returns when it has played.
  Future<void> beep() async {
    try {
      _note('beep');
      await _channel.invokeMethod<Object?>('beep');
    } on MissingPluginException {
      // Tests / desktop: no sound.
    } catch (_) {}
  }

  /// After the mic stops. Speech-to-text turns the session off when it ends;
  /// turn it straight back on so the headset link stays up for the next temp.
  Future<void> afterListen() async {
    if (!isOpen) return;
    try {
      _note('reassert');
      _apply(await _channel.invokeMethod<Object?>('reassert'));
    } on MissingPluginException {
      // ignore
    } catch (_) {}
  }

  /// Temps tab closed.
  Future<void> close() async {
    if (_holders == 0) return;
    _holders--;
    if (_holders > 0) return;
    try {
      _note('close');
      await _channel.invokeMethod<Object?>('close');
    } on MissingPluginException {
      // ignore
    } catch (_) {}
    route = 'Not set';
    headset = false;
    kind = '';
    notifyListeners();
  }

  @visibleForTesting
  int get holders => _holders;
}
