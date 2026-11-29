import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets/common.dart';
import 'flic_service.dart';

Color flicDotColor(FlicStatus s) => switch (s) {
      FlicStatus.ready => MerkColors.green,
      FlicStatus.restoring || FlicStatus.connecting || FlicStatus.scanning || FlicStatus.disconnected => MerkColors.amber,
      _ => const Color(0xFF9AA3AC),
    };

class FlicStatusRow extends StatelessWidget {
  const FlicStatusRow({super.key, required this.flic, this.dot = 12});
  final FlicService flic;
  final double dot;
  @override
  Widget build(BuildContext context) => Row(children: [
        Container(width: dot, height: dot, decoration: BoxDecoration(color: flicDotColor(flic.status), shape: BoxShape.circle)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Flic button', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: MerkColors.ink)),
            Text(flic.statusText, style: const TextStyle(color: MerkColors.muted, fontSize: 14)),
          ]),
        ),
      ]);
}

/// Settings > Flic card (Asphalt's pairing, Crete Pro's look).
class FlicCard extends StatelessWidget {
  const FlicCard({super.key, required this.flic});
  final FlicService flic;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: flic,
      builder: (context, _) => FieldCard(padding: const EdgeInsets.fromLTRB(16, 14, 16, 16), children: [
        Padding(padding: const EdgeInsets.only(bottom: 8), child: FlicStatusRow(flic: flic)),
        if (flic.scanning)
          BigButton('Stop pairing', key: const ValueKey('flic-stop'), style: BtnStyle.outline, height: 50, fontSize: 16, onPressed: flic.cancelPairing)
        else
          BigButton(flic.buttonId == null ? 'Pair a Flic' : 'Pair new Flic', key: const ValueKey('flic-pair'), height: 50, fontSize: 16, onPressed: () {
            flic.pairNew();
            showFlicPairingSheet(context, flic);
          }),
        if (flic.buttonId != null && !flic.scanning)
          BigButton('Forget this Flic', key: const ValueKey('flic-forget'), style: BtnStyle.outlineMuted, height: 50, fontSize: 16, onPressed: () async {
            if (await confirm(context, title: 'Forget this Flic?', body: 'You can pair it again any time.', yes: 'Forget')) flic.forget();
          }),
      ]),
    );
  }
}

Future<void> showFlicPairingSheet(BuildContext context, FlicService flic) {
  return showFieldSheet<void>(
    context,
    (ctx) => ListenableBuilder(
      listenable: flic,
      builder: (ctx, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: Text('Flic button', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: MerkColors.ink)),
        ),
        Row(children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(color: flicDotColor(flic.status), shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Expanded(child: Text(flic.statusText, style: const TextStyle(color: MerkColors.muted, fontSize: 15))),
        ]),
        const SizedBox(height: 2),
        if (flic.scanning)
          BigButton('Stop pairing', key: const ValueKey('flic-sheet-stop'), style: BtnStyle.outline, onPressed: () async {
            await flic.cancelPairing();
            if (ctx.mounted) Navigator.pop(ctx);
          })
        else
          BigButton('Done', onPressed: () => Navigator.pop(ctx)),
        const Muted(
          'Once paired, the Flic reconnects by itself the next time you open the app. Pairing and Forget stay in Settings — nothing about pairing is on the Sample page.',
          top: 12,
        ),
      ]),
    ),
  );
}

/// The small (i) on the Sample page: what each Flic press does.
Future<void> showFlicInfoSheet(BuildContext context) {
  Widget line(String b, String rest) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text.rich(
          TextSpan(children: [
            TextSpan(text: b, style: const TextStyle(fontWeight: FontWeight.w700)),
            TextSpan(text: ' — $rest'),
          ]),
          style: const TextStyle(fontSize: 16, height: 1.55, color: MerkColors.ink),
        ),
      );
  return showFieldSheet<void>(
    context,
    (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      const Padding(
        padding: EdgeInsets.only(bottom: 12),
        child: Text('Flic', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: MerkColors.ink)),
      ),
      line('1 click', 'next truck time (Arrived → Placed → Sampled → Cast)'),
      line('2 clicks', 'voice record the next test'),
      line('Click and hold', 'voice command: any test plus a value (no truck times)'),
      const Muted('Everything also works on screen, no Flic or Bluetooth needed.', size: 14, top: 8),
    ]),
  );
}
