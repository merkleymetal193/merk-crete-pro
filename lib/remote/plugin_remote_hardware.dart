import 'dart:io';

import 'package:flic_button/flic_button.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'remote_hardware.dart';

/// Real Bluetooth remote hardware via the `flic_button` plugin (official flic2lib).
/// The Bluetooth remote does not need an app ID or secret.
///
/// The plugin's manager is created once ([init]) and never disposed: the iOS
/// Bluetooth remote SDK only supports `configure` once per launch.
class PluginRemoteHardware extends RemoteHardware implements Flic2Listener {
  FlicButtonPlugin? _plugin;
  RemoteEvents? _e;

  @override
  Future<void> init(RemoteEvents events) async {
    _e = events;
    if (_plugin != null) return;
    await _requestPermissions();
    try {
      _plugin = FlicButtonPlugin(flic2listener: this);
      await _plugin!.invokation;
    } on MissingPluginException {
      _plugin = null;
      events.onError('Bluetooth remote can only connect on a real phone.');
    } catch (_) {
      // Already initialized natively is fine.
    }
  }

  @override
  Future<List<String>> knownButtons() async {
    try {
      final b = await _plugin?.getFlic2Buttons() ?? const <Flic2Button>[];
      return [for (final x in b) x.uuid];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> connect(String uuid) async {
    try {
      await _plugin?.connectButton(uuid);
      await _plugin?.listenToFlic2Button(uuid);
    } catch (_) {}
  }

  @override
  Future<void> disconnect(String uuid) async {
    try {
      await _plugin?.disconnectButton(uuid);
    } catch (_) {}
  }

  @override
  Future<void> scanForNew() async {
    try {
      await _plugin?.scanForFlic2();
    } catch (_) {
      _e?.onError("Couldn't scan for a Bluetooth remote. Check that Bluetooth is on.");
    }
  }

  @override
  Future<void> cancelScan() async {
    try {
      await _plugin?.cancelScanForFlic2();
    } catch (_) {}
  }

  @override
  Future<void> forget(String uuid) async {
    try {
      await _plugin?.forgetButton(uuid);
    } catch (_) {}
  }

  Future<void> _requestPermissions() async {
    try {
      if (Platform.isAndroid) {
        await Permission.bluetoothScan.request();
        await Permission.bluetoothConnect.request();
        return;
      }
      await Permission.bluetooth.request();
    } catch (_) {}
  }

  @override
  void onButtonClicked(Flic2ButtonClick buttonClick) {
    _e?.onPress(RemotePress(
      isHold: buttonClick.isHold,
      isSingleClick: buttonClick.isSingleClick,
      isDoubleClick: buttonClick.isDoubleClick,
      wasQueued: buttonClick.wasQueued,
      clickAgeMs: buttonClick.clickAge,
    ));
  }

  /// iOS: buttonIsReady.
  @override
  void onButtonFound(Flic2Button button) => _e?.onReady(button.uuid);

  /// iOS: managerDidRestoreState, once per paired button.
  @override
  void onPairedButtonDiscovered(Flic2Button button) => _e?.onRestored([button.uuid]);

  @override
  void onButtonConnected() => _e?.onConnected();

  @override
  void onScanStarted() => _e?.onScanStarted();

  @override
  void onScanCompleted() => _e?.onScanFinished();

  /// iOS: a scan paired a new button (address only).
  @override
  void onButtonDiscovered(String buttonAddress) => _e?.onPaired(null);

  @override
  void onButtonUpOrDown(Flic2ButtonUpOrDown button) {
    if (button.isDown) _e?.onDown?.call();
  }

  @override
  void onFlic2Error(String error) => _e?.onError(error);
}
