import 'package:flutter/material.dart';

import '../theme.dart';
import '../voice/voice_engine.dart';
import 'common.dart';

/// "Hold to talk": press and hold to dictate, release to stop.
class HoldToTalkButton extends StatefulWidget {
  const HoldToTalkButton({super.key, required this.voice, required this.onWords});
  final VoiceEngine voice;
  final ValueChanged<String> onWords;
  @override
  State<HoldToTalkButton> createState() => _HoldToTalkButtonState();
}

class _HoldToTalkButtonState extends State<HoldToTalkButton> {
  bool _on = false;

  Future<void> _start() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _on = true);
    final ok = await widget.voice.startHold();
    if (!ok && mounted) {
      setState(() => _on = false);
      toast(context, 'Turn on the microphone and speech for MERK Crete Pro in the phone Settings.');
    }
  }

  Future<void> _stop() async {
    if (!_on) return;
    setState(() => _on = false);
    final w = (await widget.voice.stopHold()).trim();
    if (w.isNotEmpty) widget.onWords(w);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Listener(
        onPointerDown: (_) => _start(),
        onPointerUp: (_) => _stop(),
        onPointerCancel: (_) => _stop(),
        child: Container(
          key: const ValueKey('hold-to-talk'),
          height: 56,
          decoration: BoxDecoration(color: _on ? MerkColors.accent : MerkColors.mintButton, borderRadius: BorderRadius.circular(16)),
          alignment: Alignment.center,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.mic, color: _on ? Colors.white : MerkColors.accent),
            const SizedBox(width: 8),
            Text(_on ? 'Listening… release to stop' : 'Hold to talk',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _on ? Colors.white : MerkColors.ink)),
          ]),
        ),
      ),
    );
  }
}
