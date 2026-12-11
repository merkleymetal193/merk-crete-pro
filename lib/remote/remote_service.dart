import 'dart:async';

import 'package:flutter/foundation.dart';

import 'remote_hardware.dart';
import 'plugin_remote_hardware.dart';

/// Where the Bluetooth remote is, driven only by what the Bluetooth remote SDK reports.
enum RemoteStatus { off, noButton, restoring, connecting, ready, disconnected, scanning, unavailable }

/// App-lifetime Bluetooth remote service.
///
/// * [start] runs once at launch: configures the SDK once, waits for iOS to
///   restore the paired button, and reconnects it with no taps.
/// * The paired button id is saved ([buttonId], [onPersist]).
/// * "Off" only stops listening; the SDK manager is never torn down.
/// * Lost links retry every [retryEvery]; [onResume] retries too.
/// * Clicks go to [onClick] / [onHold] (the open test's temps). With no test
///   open, [onUnhandled] is told so the app can say where to go.
class RemoteService extends ChangeNotifier {
  RemoteService({
    RemoteHardware? hardware,
    this.retryEvery = const Duration(seconds: 5),
    this.restoreWait = const Duration(seconds: 3),
  }) : _injected = hardware;

  final RemoteHardware? _injected;
  RemoteHardware? _created;
  final Duration retryEvery;
  final Duration restoreWait;

  RemoteHardware get _hw => _injected ?? (_created ??= PluginRemoteHardware());

  RemoteStatus status = RemoteStatus.off;
  String? message;
  String? buttonId;
  bool enabled = true;
  bool _started = false;
  bool _disposed = false;
  Timer? _retry;
  Completer<void>? _restored;

  /// Save [buttonId] / [enabled].
  VoidCallback? onPersist;

  /// MERK Crete Pro mapping (Chris): single click = next truck time, stamped on
  /// button-DOWN so it lands in well under 0.5 s; double click = voice record
  /// the next test; click and hold = voice command (no truck times).
  ///
  /// [onDownStamp] runs the instant the button goes down and returns true if
  /// it stamped a truck time. If the press turns out to be a double click or
  /// a hold (or an old queued press), [onCancelDown] undoes that stamp.
  bool Function()? onDownStamp;
  VoidCallback? onCancelDown;

  /// A single click whose button-down was missed (stamps then).
  void Function(int ageMs)? onClick;
  VoidCallback? onDouble;
  VoidCallback? onHold;
  VoidCallback? onUnhandled;

  bool _pending = false;
  bool _downStamped = false;
  Timer? _pendingTimer;
  DateTime _readyAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Downs right after a (re)connect are usually the button flushing old
  /// presses; let the classified (queued) event decide those.
  static const reconnectQuietMs = 1200;

  /// Last 50 SDK events with times, for the Bluetooth remote sheet's debug list.
  final List<String> log = [];

  bool get connected => status == RemoteStatus.ready;
  bool get scanning => status == RemoteStatus.scanning;
  bool get busy => status == RemoteStatus.restoring || status == RemoteStatus.connecting || status == RemoteStatus.scanning;
  bool get started => _started;

  /// Ignore buffered clicks older than this so a button coming back in
  /// range doesn't dump stale presses into the temp fields.
  static const queuedMaxAgeMs = 3000;

  String get statusText => switch (status) {
        RemoteStatus.off => 'Off. Turn on to use the Bluetooth remote.',
        RemoteStatus.noButton => 'No Bluetooth remote paired yet. Tap Pair new Bluetooth remote.',
        RemoteStatus.restoring => 'Finding your Bluetooth remote…',
        RemoteStatus.connecting => 'Connecting. Click the Bluetooth remote once if it is asleep.',
        RemoteStatus.ready => 'Connected. Reconnects on launch.',
        RemoteStatus.disconnected => 'Not connected. Retrying… keep the Bluetooth remote nearby.',
        RemoteStatus.scanning => 'Scanning. Hold the Bluetooth remote until it lights up.',
        RemoteStatus.unavailable => message ?? 'Bluetooth remote is not available on this device.',
      };

  void _note(String s) {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    log.add('${two(n.hour)}:${two(n.minute)}:${two(n.second)} $s');
    if (log.length > 50) log.removeAt(0);
  }

  void _set(RemoteStatus s, [String? msg]) {
    if (_disposed) return;
    status = s;
    message = msg;
    _note('state ${s.name}${msg == null ? '' : ' ($msg)'}');
    notifyListeners();
  }

  late final RemoteEvents _events = RemoteEvents(
    onPress: handlePress,
    onDown: handleDown,
    onRestored: (ids) {
      _note('restored ${ids.length}');
      if (!(_restored?.isCompleted ?? true)) _restored!.complete();
      if (enabled && buttonId != null && ids.contains(buttonId) && status != RemoteStatus.ready) {
        _hw.connect(buttonId!);
      }
    },
    onReady: (id) {
      _note('ready');
      if (!enabled) return;
      if (buttonId == null) {
        buttonId = id;
        onPersist?.call();
      }
      if (id == buttonId) {
        _retry?.cancel();
        _readyAt = DateTime.now();
        _set(RemoteStatus.ready);
      }
    },
    onConnected: () {
      _note('link up');
      if (enabled && status != RemoteStatus.ready && status != RemoteStatus.scanning) _set(RemoteStatus.connecting);
    },
    onPaired: (id) async {
      _note('paired');
      final known = await _hw.knownButtons();
      final newId = id ?? (known.where((k) => k != buttonId).isNotEmpty ? known.where((k) => k != buttonId).last : (known.isEmpty ? null : known.last));
      if (newId == null) {
        _set(buttonId == null ? RemoteStatus.noButton : RemoteStatus.disconnected, 'Pairing did not finish. Try again.');
        return;
      }
      buttonId = newId;
      enabled = true;
      onPersist?.call();
      _set(RemoteStatus.connecting);
      await _hw.connect(newId);
      _startRetry();
    },
    onScanStarted: () => _set(RemoteStatus.scanning),
    onScanFinished: () {
      _note('scan done');
      if (status == RemoteStatus.scanning) {
        _set(buttonId == null ? RemoteStatus.noButton : RemoteStatus.connecting);
      }
    },
    onError: (m) {
      _note('error $m');
      if (status == RemoteStatus.scanning) {
        _set(buttonId == null ? RemoteStatus.noButton : RemoteStatus.disconnected, 'No Bluetooth remote found. Hold the button for a few seconds, then try again.');
      } else if (m.contains('real phone')) {
        _set(RemoteStatus.unavailable, m);
      } else if (enabled && buttonId != null) {
        _set(RemoteStatus.disconnected);
        _startRetry();
      }
    },
  );

  /// Once per app launch (main), after the store has loaded.
  Future<void> start({String? savedId, bool enabled = true}) async {
    if (_started) return;
    _started = true;
    buttonId = savedId;
    this.enabled = enabled;
    _note('start');
    await _hw.init(_events);
    if (status == RemoteStatus.unavailable) return;
    if (!enabled) {
      _set(RemoteStatus.off);
      return;
    }
    await _connectSaved();
  }

  Future<void> _connectSaved() async {
    if (_disposed || !enabled) return;
    var known = await _hw.knownButtons();
    if (known.isEmpty || (buttonId != null && !known.contains(buttonId))) {
      // iOS restores paired buttons a moment after launch.
      _set(RemoteStatus.restoring);
      _restored = Completer<void>();
      await _restored!.future.timeout(restoreWait, onTimeout: () {});
      known = await _hw.knownButtons();
    }
    if (_disposed || !enabled || status == RemoteStatus.ready || status == RemoteStatus.scanning) return;
    if (buttonId == null && known.isNotEmpty) {
      buttonId = known.first;
      onPersist?.call();
    }
    final id = buttonId;
    if (id == null) {
      _set(RemoteStatus.noButton);
      return;
    }
    _set(RemoteStatus.connecting);
    await _hw.connect(id);
    _startRetry();
  }

  void _startRetry() {
    _retry?.cancel();
    _retry = Timer.periodic(retryEvery, (_) {
      if (_disposed || !enabled || buttonId == null || status == RemoteStatus.ready || status == RemoteStatus.scanning) {
        _retry?.cancel();
        return;
      }
      _note('retry');
      _hw.connect(buttonId!);
    });
  }

  /// App came back to the front.
  Future<void> onResume() async {
    if (!_started || !enabled || status == RemoteStatus.ready || status == RemoteStatus.scanning) return;
    await _connectSaved();
  }

  Future<void> turnOn() async {
    enabled = true;
    onPersist?.call();
    if (!_started) return start(savedId: buttonId);
    await _connectSaved();
  }

  Future<void> turnOff() async {
    enabled = false;
    onPersist?.call();
    _retry?.cancel();
    final id = buttonId;
    if (id != null) await _hw.disconnect(id);
    _set(RemoteStatus.off);
  }

  Future<void> pairNew() async {
    if (!_started) await start(savedId: buttonId);
    enabled = true;
    _set(RemoteStatus.scanning);
    await _hw.scanForNew();
  }

  Future<void> cancelPairing() async {
    await _hw.cancelScan();
    _set(buttonId == null ? RemoteStatus.noButton : RemoteStatus.connecting);
    if (buttonId != null) await _connectSaved();
  }

  Future<void> forget() async {
    final id = buttonId;
    _retry?.cancel();
    if (id != null) {
      await _hw.disconnect(id);
      await _hw.forget(id);
    }
    buttonId = null;
    onPersist?.call();
    _set(RemoteStatus.noButton);
  }

  /// Older names kept for Home / tests.
  Future<void> connect() => status == RemoteStatus.noButton ? pairNew() : turnOn();
  Future<void> disconnect() => turnOff();

  /// Button went down (straight from the SDK).
  void handleDown() {
    if (!enabled || status == RemoteStatus.scanning) return;
    if (DateTime.now().difference(_readyAt).inMilliseconds < reconnectQuietMs) {
      _note('down (ignored, just connected)');
      return;
    }
    if (_pending) return; // second press of a double click
    if (status != RemoteStatus.ready) {
      _retry?.cancel();
      _readyAt = DateTime.fromMillisecondsSinceEpoch(0);
      _set(RemoteStatus.ready);
    }
    _pending = true;
    _downStamped = false;
    _note('down');
    if (onDownStamp != null) {
      _downStamped = onDownStamp!();
    }
    _pendingTimer?.cancel();
    // If the click type never arrives, keep what was stamped.
    _pendingTimer = Timer(const Duration(milliseconds: 2500), _clearPending);
  }

  void _clearPending() {
    _pendingTimer?.cancel();
    _pending = false;
    _downStamped = false;
  }

  void _cancelDown() {
    if (_pending && _downStamped) onCancelDown?.call();
    _clearPending();
  }

  /// Classified press from the SDK (comes after the double-click window).
  void handlePress(RemotePress press) {
    if (!enabled) return;
    if (press.wasQueued && press.clickAgeMs > queuedMaxAgeMs) {
      _note('old queued press ignored');
      _cancelDown();
      return;
    }
    if (status != RemoteStatus.ready) {
      // A click proves the link is up.
      _retry?.cancel();
      _set(RemoteStatus.ready);
    }
    _note(press.isHold ? 'hold' : (press.isDoubleClick ? 'double' : (press.isSingleClick ? 'click' : 'other')));
    if (press.isHold) {
      _cancelDown();
      hold();
    } else if (press.isDoubleClick) {
      _cancelDown();
      doubleClick();
    } else if (press.isSingleClick) {
      if (_pending) {
        if (_downStamped && press.wasQueued && press.clickAgeMs > 0) {
          // The press waited in the button while the link was down: the
          // down-stamp got the arrival time, so re-stamp at the real press time.
          _cancelDown();
          click(press.clickAgeMs);
          return;
        }
        // Already stamped on button-down.
        if (!_downStamped && onDownStamp == null) onUnhandled?.call();
        if (!_downStamped && onDownStamp != null) onNothingStamped?.call();
        _clearPending();
      } else {
        click(press.wasQueued ? press.clickAgeMs : 0);
      }
    }
  }

  /// A single click on an open sample whose four truck times are all stamped.
  void Function()? onNothingStamped;

  void click([int ageMs = 0]) => onClick != null ? onClick!(ageMs) : onUnhandled?.call();
  void doubleClick() => onDouble != null ? onDouble!() : onUnhandled?.call();
  void hold() => onHold != null ? onHold!() : onUnhandled?.call();

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _pendingTimer?.cancel();
    super.dispose();
  }
}
