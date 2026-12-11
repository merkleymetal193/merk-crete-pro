import 'dart:async';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'audio_owner.dart';

/// Speech for MERK Crete Pro, built on Asphalt's proven audio path: one
/// [AudioOwner] holds the session and the headset route (Bluetooth mic works),
/// the beep plays through the same route, and the mic stops on the final
/// result so the next capture is free right away. Speech runs on the phone.
class VoiceEngine {
  VoiceEngine({AudioOwner? audio, this.listenFor = const Duration(seconds: 8)}) : audio = audio ?? AudioOwner();

  final AudioOwner audio;
  final Duration listenFor;

  /// Tests: return these words instead of using the mic.
  Future<String> Function(String mode, String prompt)? testListen;

  FlutterTts? _tts;
  SpeechToText? _speech;
  bool _ready = false;
  String _holdWords = '';
  bool _holding = false;
  Completer<void>? _holdFinal;

  bool get holding => _holding;

  Future<bool> _init() async {
    if (_ready) return true;
    try {
      final mic = await Permission.microphone.request();
      final sp = await Permission.speech.request();
      if (mic.isDenied || mic.isPermanentlyDenied || sp.isDenied || sp.isPermanentlyDenied) return false;
    } catch (_) {}
    final s = _speech ??= SpeechToText();
    try {
      var ok = await s.initialize();
      if (!ok) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
        ok = await s.initialize();
      }
      _ready = ok;
    } catch (_) {
      _ready = false;
    }
    return _ready;
  }

  Future<void> _speak(String text) async {
    final t = _tts ??= FlutterTts();
    try {
      await t.setSharedInstance(true);
      await t.autoStopSharedSession(false);
      await t.awaitSpeakCompletion(true);
      await t.speak(text);
    } catch (_) {}
  }

  /// Bluetooth remote double click: say the test name, beep, listen. Null = mic/speech off.
  Future<String?> promptAndListen(String prompt) async {
    if (testListen != null) return testListen!('prompt', prompt);
    if (!await _init()) return null;
    await audio.open();
    try {
      await audio.ensureReady();
      await _speak(prompt);
      await audio.beep();
      return await _listen(pause: const Duration(seconds: 3));
    } finally {
      await audio.afterListen();
      await audio.close();
    }
  }

  /// Bluetooth remote hold: beep, then listen for "test value" commands.
  Future<String?> listenCommand() async {
    if (testListen != null) return testListen!('command', '');
    if (!await _init()) return null;
    await audio.open();
    try {
      await audio.ensureReady();
      await audio.beep();
      return await _listen(pause: const Duration(milliseconds: 2500));
    } finally {
      await audio.afterListen();
      await audio.close();
    }
  }

  /// Hold a box (or Hold to talk): beep and listen until [stopHold].
  Future<bool> startHold() async {
    if (testListen != null) {
      _holding = true;
      return true;
    }
    if (_holding) return true;
    if (!await _init()) return false;
    _holding = true;
    _holdWords = '';
    _holdFinal = Completer<void>();
    await audio.open();
    await audio.ensureReady();
    await audio.beep();
    if (!_holding) return true;
    try {
      await _speech!.listen(
        onResult: (r) {
          if (r.recognizedWords.trim().isNotEmpty) _holdWords = r.recognizedWords;
          if (r.finalResult && !(_holdFinal?.isCompleted ?? true)) _holdFinal!.complete();
        },
        listenFor: const Duration(seconds: 60),
        pauseFor: const Duration(seconds: 30),
        listenOptions: SpeechListenOptions(partialResults: true, cancelOnError: true, listenMode: ListenMode.dictation),
      );
    } catch (_) {}
    return true;
  }

  /// Release: stop and return what was heard.
  Future<String> stopHold({String testWords = ''}) async {
    if (testListen != null) {
      _holding = false;
      return testListen!('hold', testWords);
    }
    if (!_holding) return '';
    _holding = false;
    try {
      await _speech?.stop();
      await (_holdFinal?.future ?? Future<void>.value()).timeout(const Duration(milliseconds: 900), onTimeout: () {});
    } catch (_) {}
    await audio.afterListen();
    await audio.close();
    return _holdWords;
  }

  Future<String> _listen({required Duration pause}) async {
    final s = _speech!;
    var words = '';
    final done = Completer<void>();
    try {
      await s.listen(
        onResult: (r) {
          if (r.recognizedWords.trim().isNotEmpty) words = r.recognizedWords;
          if (r.finalResult && !done.isCompleted) done.complete();
        },
        listenFor: listenFor,
        pauseFor: pause,
        listenOptions: SpeechListenOptions(partialResults: true, cancelOnError: true, listenMode: ListenMode.confirmation),
      );
    } catch (_) {
      return '';
    }
    final started = DateTime.now();
    final deadline = started.add(listenFor);
    while (!done.isCompleted && DateTime.now().isBefore(deadline)) {
      final stopped = !s.isListening && DateTime.now().difference(started).inMilliseconds > 1500;
      if (stopped || (!s.isListening && words.trim().isNotEmpty)) break;
      await Future.any([done.future, Future<void>.delayed(const Duration(milliseconds: 100))]);
    }
    try {
      await s.stop();
    } catch (_) {}
    return words;
  }
}
