import 'models.dart';
import 'voice/voice_parse.dart';

/// Applies "temp 45" style commands to a sample. Truck times are never
/// touched by voice. Returns the lines to show ("Concrete temp 66").
List<String> applyVoiceCommands(FieldSample s, List<VoiceCommand> cmds) {
  final out = <String>[];
  for (final c in cmds) {
    final v = c.delete ? '' : (c.value ?? '');
    switch (c.target) {
      case VoiceTarget.ambient:
        s.results[ResultField.ambient] = v;
      case VoiceTarget.concrete:
        s.results[ResultField.concrete] = v;
      case VoiceTarget.slump:
        s.results[ResultField.slump] = v;
      case VoiceTarget.air:
        s.results[ResultField.air] = v;
      case VoiceTarget.gross:
        s.gross = v;
      case VoiceTarget.tare:
        s.tare = v;
      case VoiceTarget.vom:
        s.vom = v;
    }
    out.add(c.summary);
  }
  return out;
}

/// Puts a spoken number into one result box (the unit weight box takes the
/// gross weight). If the words name another test ("slump 5"), that wins.
String? applySpokenToField(FieldSample s, ResultField f, String words) {
  final cmds = parseVoiceCommands(words);
  if (cmds.isNotEmpty) return applyVoiceCommands(s, cmds).join(', ');
  if (RegExp(r'\b(delete|clear|erase)\b', caseSensitive: false).hasMatch(words)) {
    setResult(s, f, '');
    return '${f.label} cleared';
  }
  final n = parseSpokenNumber(words);
  if (n == null) return null;
  setResult(s, f, n);
  return '${f == ResultField.unitWeight ? 'Gross wt' : f.label} $n';
}

void setResult(FieldSample s, ResultField f, String v) {
  if (f == ResultField.unitWeight) {
    s.gross = v;
  } else {
    s.results[f] = v;
  }
}
