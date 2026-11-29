/// Turns spoken words into test values. Runs on the phone, no signal needed.
///
/// Rules (Chris): "degrees" is ignored, "point" = ".", "o"/"oh" = 0.
/// Number words ("forty five point five") work as well as digits.
library;

/// What a voice command can set. `gross` is the unit weight gross weight.
enum VoiceTarget { ambient, concrete, slump, air, gross, tare, vom }

extension VoiceTargetLabel on VoiceTarget {
  String get label => switch (this) {
        VoiceTarget.ambient => 'Ambient temp',
        VoiceTarget.concrete => 'Concrete temp',
        VoiceTarget.slump => 'Slump',
        VoiceTarget.air => 'Air',
        VoiceTarget.gross => 'Gross wt',
        VoiceTarget.tare => 'Tare',
        VoiceTarget.vom => 'VOM',
      };
}

class VoiceCommand {
  const VoiceCommand(this.target, this.value, {this.delete = false});
  final VoiceTarget target;

  /// Exact text to put in the box (one decimal point at most).
  final String? value;
  final bool delete;

  String get summary => delete ? '${target.label} cleared' : '${target.label} $value';

  @override
  bool operator ==(Object other) => other is VoiceCommand && other.target == target && other.value == value && other.delete == delete;

  @override
  int get hashCode => Object.hash(target, value, delete);

  @override
  String toString() => summary;
}

const _ones = {
  'zero': 0, 'o': 0, 'oh': 0, 'one': 1, 'two': 2, 'to': 2, 'too': 2, 'three': 3, 'four': 4, 'for': 4, 'five': 5,
  'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'eleven': 11, 'twelve': 12, 'thirteen': 13,
  'fourteen': 14, 'fifteen': 15, 'sixteen': 16, 'seventeen': 17, 'eighteen': 18, 'nineteen': 19,
};
const _tens = {'twenty': 20, 'thirty': 30, 'forty': 40, 'fourty': 40, 'fifty': 50, 'sixty': 60, 'seventy': 70, 'eighty': 80, 'ninety': 90};

/// Normalizes the words: lower case, "degrees" and units dropped, "point" -> ".",
/// "o"/"oh" -> "0", number words -> digits.
List<String> normalizeTokens(String words) {
  var t = words.toLowerCase();
  t = t.replaceAll('°', ' ');
  t = t.replaceAll(RegExp(r'(\d),(\d)'), r'$1$2');
  // "44.4" from the recognizer stays; split letters from digits ("45f" -> "45 f").
  t = t.replaceAll(RegExp(r'(\d)([a-z])'), r'$1 $2').replaceAll(RegExp(r'([a-z])(\d)'), r'$1 $2');
  t = t.replaceAll(RegExp(r'[^a-z0-9. %]'), ' ');
  final raw = t.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  const drop = {'degrees', 'degree', 'fahrenheit', 'f', 'inches', 'inch', 'in', 'percent', '%', 'pcf', 'pounds', 'pound', 'lbs', 'lb', 'is', 'the', 'and', 'equals', 'set', 'at', 'of', 'a'};
  final out = <String>[];
  var i = 0;
  bool digits(String x) => RegExp(r'^\d+$').hasMatch(x);
  String fmt(double v) {
    var t = v.toStringAsFixed(2);
    t = t.replaceAll(RegExp(r'0+$'), '');
    return t.endsWith('.') ? t.substring(0, t.length - 1) : t;
  }

  while (i < raw.length) {
    final w = raw[i];
    final prev = i > 0 ? raw[i - 1] : '';
    // "a hundred and five" -> 105 ("a" counts as one before "hundred").
    if (w == 'a' && i + 1 < raw.length && raw[i + 1] == 'hundred') {
      out.add('1');
      i++;
      continue;
    }
    // "four and a half" -> 4.5, "one half" -> 0.5.
    if (w == 'half' || w == 'halves') {
      var whole = 0.0;
      if (prev == 'one' && out.isNotEmpty && out.last == '1') out.removeLast();
      if (out.isNotEmpty && digits(out.last)) whole = double.parse(out.removeLast());
      out.add(fmt(whole + 0.5));
      i++;
      continue;
    }
    // "three quarters" -> 0.75, "four and a quarter" -> 4.25,
    // "four and three quarters" -> 4.75.
    if (w == 'quarter' || w == 'quarters') {
      var frac = 0.25;
      if (prev != 'a' && out.isNotEmpty && digits(out.last) && int.parse(out.last) >= 1 && int.parse(out.last) <= 3) {
        frac = int.parse(out.removeLast()) / 4;
      }
      var whole = 0.0;
      if (out.isNotEmpty && digits(out.last)) whole = double.parse(out.removeLast());
      out.add(fmt(whole + frac));
      i++;
      continue;
    }
    if (drop.contains(w)) {
      i++;
      continue;
    }
    if (w == 'point' || w == 'dot' || w == '.') {
      out.add('.');
      i++;
      continue;
    }
    if (_tens.containsKey(w)) {
      var v = _tens[w]!;
      if (i + 1 < raw.length && _ones.containsKey(raw[i + 1]) && _ones[raw[i + 1]]! < 10 && !{'o', 'oh', 'zero', 'to', 'too', 'for'}.contains(raw[i + 1])) {
        v += _ones[raw[i + 1]]!;
        i++;
      }
      out.add('$v');
      i++;
      continue;
    }
    if (w == 'hundred') {
      var v = (out.isNotEmpty && RegExp(r'^\d+$').hasMatch(out.last) ? int.parse(out.removeLast()) : 1) * 100;
      if (i + 1 < raw.length && raw[i + 1] == 'and') i++;
      if (i + 1 < raw.length && _tens.containsKey(raw[i + 1])) {
        v += _tens[raw[i + 1]]!;
        i++;
        if (i + 1 < raw.length && _ones.containsKey(raw[i + 1]) && _ones[raw[i + 1]]! < 10) {
          v += _ones[raw[i + 1]]!;
          i++;
        }
      } else if (i + 1 < raw.length && _ones.containsKey(raw[i + 1])) {
        v += _ones[raw[i + 1]]!;
        i++;
      }
      out.add('$v');
      i++;
      continue;
    }
    if (_ones.containsKey(w)) {
      // "to"/"too"/"for" only count as numbers right after a number or point.
      if ({'to', 'too', 'for'}.contains(w) && !(out.isNotEmpty && (out.last == '.' || RegExp(r'^\d').hasMatch(out.last)))) {
        i++;
        continue;
      }
      out.add('${_ones[w]}');
      i++;
      continue;
    }
    out.add(w);
    i++;
  }
  return out;
}

bool _isNumTok(String w) => w == '.' || RegExp(r'^\d+(\.\d*)?$|^\.\d+$').hasMatch(w);

/// Joins a run of number tokens into one value with at most one ".".
/// "44" "." "4" -> "44.4"; "4" "." "5" -> "4.5"; "1" "0" "0" -> "100".
String? _joinNumber(List<String> toks) {
  if (toks.isEmpty) return null;
  // Two separate whole numbers ("65 4") are two values, not "654": don't
  // guess, so the inspector hears "Didn't catch". Single digits ("1 0 5")
  // still join.
  final whole = <String>[];
  for (final t in toks) {
    if (t == '.' || t.contains('.')) break;
    whole.add(t);
  }
  if (whole.length >= 2 && whole.any((t) => t.length > 1)) return null;
  final buf = StringBuffer();
  var dot = false;
  for (final t in toks) {
    if (t == '.') {
      if (dot) break;
      dot = true;
      buf.write('.');
      continue;
    }
    if (t.contains('.')) {
      if (dot) {
        buf.write(t.replaceAll('.', ''));
      } else {
        dot = true;
        buf.write(t);
      }
      continue;
    }
    buf.write(t);
  }
  var s = buf.toString();
  if (s.startsWith('.')) s = '0$s';
  if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  if (s.isEmpty || double.tryParse(s) == null) return null;
  return s;
}

/// Just a number ("sixty six", "4 point 5", "o point 4 5").
String? parseSpokenNumber(String words) {
  final toks = normalizeTokens(words);
  final run = <String>[];
  for (final t in toks) {
    if (_isNumTok(t)) {
      run.add(t);
    } else if (run.isNotEmpty) {
      break;
    }
  }
  return _joinNumber(run);
}

/// Spoken test names, longest first so "air temp" wins over "air".
/// "amb" is ambient; bare "temp" is concrete. Homophones of "air" are
/// included because speech-to-text often hears "heir" / "hair" / "aire".
/// "are" is not included: it is a common word ("we are at 5 slump").
const _names = <List<String>, VoiceTarget>{
  ['ambient', 'temperature']: VoiceTarget.ambient,
  ['ambient', 'temp']: VoiceTarget.ambient,
  ['amb', 'temperature']: VoiceTarget.ambient,
  ['amb', 'temp']: VoiceTarget.ambient,
  ['air', 'temperature']: VoiceTarget.ambient,
  ['air', 'temp']: VoiceTarget.ambient,
  ['concrete', 'temperature']: VoiceTarget.concrete,
  ['concrete', 'temp']: VoiceTarget.concrete,
  ['unit', 'weight']: VoiceTarget.gross,
  ['gross', 'weight']: VoiceTarget.gross,
  ['air', 'content']: VoiceTarget.air,
  ['ambient']: VoiceTarget.ambient,
  ['amb']: VoiceTarget.ambient,
  ['concrete']: VoiceTarget.concrete,
  ['temperature']: VoiceTarget.concrete,
  ['temp']: VoiceTarget.concrete,
  ['slump']: VoiceTarget.slump,
  ['slum']: VoiceTarget.slump,
  ['gross']: VoiceTarget.gross,
  ['weight']: VoiceTarget.gross,
  ['air']: VoiceTarget.air,
  ['heir']: VoiceTarget.air,
  ['hair']: VoiceTarget.air,
  ['err']: VoiceTarget.air,
  ['aire']: VoiceTarget.air,
  ['tare']: VoiceTarget.tare,
  ['tear']: VoiceTarget.tare,
  ['vom']: VoiceTarget.vom,
  ['volume']: VoiceTarget.vom,
};

/// "temp 45", "unit weight 44.4", "delete slump", several in any order.
/// Truck times are never voice commands.
List<VoiceCommand> parseVoiceCommands(String words) {
  final toks = normalizeTokens(words);
  final out = <VoiceCommand>[];
  final consumed = <int>{};
  var i = 0;
  var deleting = false;
  while (i < toks.length) {
    final w = toks[i];
    if (w == 'delete' || w == 'clear' || w == 'erase' || w == 'remove') {
      deleting = true;
      i++;
      continue;
    }
    VoiceTarget? target;
    var len = 0;
    for (final e in _names.entries) {
      final n = e.key;
      if (i + n.length <= toks.length) {
        var ok = true;
        for (var k = 0; k < n.length; k++) {
          if (toks[i + k] != n[k]) {
            ok = false;
            break;
          }
        }
        if (ok) {
          target = e.value;
          len = n.length;
          break;
        }
      }
    }
    if (target == null) {
      i++;
      continue;
    }
    final nameAt = i;
    i += len;
    if (deleting) {
      out.add(VoiceCommand(target, null, delete: true));
      deleting = false;
      continue;
    }
    final run = <String>[];
    while (i < toks.length && _isNumTok(toks[i])) {
      run.add(toks[i]);
      consumed.add(i);
      i++;
    }
    // "air 5.2" is the usual order. Speech often comes out "5.2 air" or
    // "5 percent air" (percent already dropped). Only Air may look back,
    // and only at a number that no earlier command already used.
    if (run.isEmpty &&
        target == VoiceTarget.air &&
        nameAt > 0 &&
        _isNumTok(toks[nameAt - 1])) {
      var start = nameAt - 1;
      while (start > 0 && _isNumTok(toks[start - 1])) {
        start--;
      }
      final idxs = [for (var k = start; k < nameAt; k++) k];
      if (idxs.every((k) => !consumed.contains(k))) {
        run.addAll(toks.sublist(start, nameAt));
        consumed.addAll(idxs);
      }
    }
    final v = _joinNumber(run);
    if (v != null) out.add(VoiceCommand(target, v));
  }
  return out;
}
