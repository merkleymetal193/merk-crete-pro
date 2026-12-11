import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets/common.dart';
import 'remote_service.dart';

Color remoteDotColor(RemoteStatus s) => switch (s) {
      RemoteStatus.ready => MerkColors.green,
      RemoteStatus.restoring || RemoteStatus.connecting || RemoteStatus.scanning || RemoteStatus.disconnected => MerkColors.amber,
      _ => const Color(0xFF9AA3AC),
    };

class RemoteStatusRow extends StatelessWidget {
  const RemoteStatusRow({super.key, required this.remote, this.dot = 12});
  final RemoteService remote;
  final double dot;
  @override
  Widget build(BuildContext context) => Row(children: [
        Container(width: dot, height: dot, decoration: BoxDecoration(color: remoteDotColor(remote.status), shape: BoxShape.circle)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Bluetooth remote', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: MerkColors.ink)),
            Text(remote.statusText, style: const TextStyle(color: MerkColors.muted, fontSize: 14)),
          ]),
        ),
      ]);
}

/// Settings > Bluetooth remote card (Asphalt's pairing, Crete Pro's look).
class RemoteCard extends StatelessWidget {
  const RemoteCard({super.key, required this.remote});
  final RemoteService remote;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: remote,
      builder: (context, _) => FieldCard(padding: const EdgeInsets.fromLTRB(16, 14, 16, 16), children: [
        Padding(padding: const EdgeInsets.only(bottom: 8), child: RemoteStatusRow(remote: remote)),
        if (remote.scanning)
          BigButton('Stop pairing', key: const ValueKey('remote-stop'), style: BtnStyle.outline, height: 50, fontSize: 16, onPressed: remote.cancelPairing)
        else
          BigButton(remote.buttonId == null ? 'Pair a Bluetooth remote' : 'Pair new Bluetooth remote', key: const ValueKey('remote-pair'), height: 50, fontSize: 16, onPressed: () {
            remote.pairNew();
            showRemotePairingSheet(context, remote);
          }),
        if (remote.buttonId != null && !remote.scanning)
          BigButton('Forget this Bluetooth remote', key: const ValueKey('remote-forget'), style: BtnStyle.outlineMuted, height: 50, fontSize: 16, onPressed: () async {
            if (await confirm(context, title: 'Forget this Bluetooth remote?', body: 'You can pair it again any time.', yes: 'Forget')) remote.forget();
          }),
      ]),
    );
  }
}

Future<void> showRemotePairingSheet(BuildContext context, RemoteService remote) {
  return showFieldSheet<void>(
    context,
    (ctx) => ListenableBuilder(
      listenable: remote,
      builder: (ctx, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: Text('Bluetooth remote', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: MerkColors.ink)),
        ),
        Row(children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(color: remoteDotColor(remote.status), shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Expanded(child: Text(remote.statusText, style: const TextStyle(color: MerkColors.muted, fontSize: 15))),
        ]),
        const SizedBox(height: 2),
        if (remote.scanning)
          BigButton('Stop pairing', key: const ValueKey('remote-sheet-stop'), style: BtnStyle.outline, onPressed: () async {
            await remote.cancelPairing();
            if (ctx.mounted) Navigator.pop(ctx);
          })
        else
          BigButton('Done', onPressed: () => Navigator.pop(ctx)),
        const Muted(
          'Once paired, the Bluetooth remote reconnects by itself the next time you open the app. Pairing and Forget stay in Settings — nothing about pairing is on the Sample page.',
          top: 12,
        ),
      ]),
    ),
  );
}

/// The small (i) on the Sample page: what each Bluetooth remote press does.
Future<void> showRemoteInfoSheet(BuildContext context) {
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
        child: Text('Bluetooth remote', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: MerkColors.ink)),
      ),
      line('1 click', 'next truck time (Arrived → Placed → Sampled → Cast)'),
      line('2 clicks', 'voice record the next test'),
      line('Click and hold', 'voice command: any test plus a value (no truck times)'),
      const Muted('Everything also works on screen, no Bluetooth remote needed.', size: 14, top: 8),
    ]),
  );
}
