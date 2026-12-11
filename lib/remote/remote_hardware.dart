/// A press from a Bluetooth remote button.
class RemotePress {
  const RemotePress({
    required this.isHold,
    required this.isSingleClick,
    this.isDoubleClick = false,
    this.wasQueued = false,
    this.clickAgeMs = 0,
  });

  final bool isHold;
  final bool isSingleClick;
  final bool isDoubleClick;
  final bool wasQueued;
  final int clickAgeMs;
}

/// Events the Bluetooth remote SDK reports. The service state is driven only by these.
class RemoteEvents {
  const RemoteEvents({
    required this.onPress,
    this.onDown,
    required this.onRestored,
    required this.onReady,
    required this.onConnected,
    required this.onPaired,
    required this.onScanStarted,
    required this.onScanFinished,
    required this.onError,
  });

  final void Function(RemotePress press) onPress;

  /// The button went down. Comes straight from the SDK with no click
  /// classification wait, so truck times can be stamped in well under 0.5 s.
  final void Function()? onDown;

  /// iOS restored already-paired buttons (uuids) after launch.
  final void Function(List<String> uuids) onRestored;

  /// A button is connected and ready to send clicks.
  final void Function(String uuid) onReady;

  /// The link came up (not ready yet).
  final void Function() onConnected;

  /// A scan paired a new button (iOS gives the address; uuid if known).
  final void Function(String? uuid) onPaired;
  final void Function() onScanStarted;
  final void Function() onScanFinished;

  /// Link dropped, failed to connect, or scan failed.
  final void Function(String message) onError;
}

/// Talks to a real Bluetooth remote (or a fake in tests).
abstract class RemoteHardware {
  /// Configure the Bluetooth remote manager. Called exactly once per app launch and never
  /// torn down: "off" only stops listening.
  Future<void> init(RemoteEvents events);

  /// Buttons the SDK knows right now (may be empty until iOS restores them).
  Future<List<String>> knownButtons();

  Future<void> connect(String uuid);
  Future<void> disconnect(String uuid);

  /// Scan and pair a new Bluetooth remote. The user holds the button until it pairs.
  Future<void> scanForNew();
  Future<void> cancelScan();

  /// Forget a paired button.
  Future<void> forget(String uuid);
}
