import 'dart:convert';

// ADD (1.0.0+21, work order Test specimens): dispatch Material Test Requests
// and Pour Notifications on a Hub work order (public.work_orders details
// .material_test_requests, else work_instructions) carry the cylinder count
// and break schedule (e.g. "2 at 28 days; 2 hold"). This file reads the
// work order rows (read only) and turns that text into Crete Pro's Test
// specimens break list (['28', '28', 'H', 'H']). Nothing here writes to the
// Hub.

/// Read access to the specimen info on public.work_orders. Kept apart from
/// the existing gateway contracts so every test fake of them is unchanged; a
/// hub that does not implement this is simply never asked.
abstract class HubWorkOrderSpecimens {
  /// id, details and work_instructions of each work order in [workOrderIds].
  Future<List<Map<String, dynamic>>> readWorkOrderSpecimens(List<String> workOrderIds);
}

/// What a work order says about one pour's specimens.
class SpecimenPlan {
  SpecimenPlan({this.mixNo = '', required this.breaks, this.size, this.total, this.slump = '', this.pouringMethod = ''});

  /// The request's mix number ('' when it names none).
  String mixNo;

  /// Break ages in Crete Pro form: '7', '28', 'H' (hold), one per specimen.
  List<String> breaks;

  /// '4x8', '6x12' or 'Beams' only when the text says so, else null.
  String? size;

  /// total_cylinders as given, when given.
  int? total;

  /// Slump target as written on the request (kept for reference only).
  String slump;

  /// Pour notification pouring method (kept for reference only).
  String pouringMethod;

  bool sameAs(SpecimenPlan o) => breaks.join(',') == o.breaks.join(',') && size == o.size;

  Map<String, dynamic> toJson() => {
        'mixNo': mixNo,
        'breaks': breaks,
        if (size != null) 'size': size,
        if (total != null) 'total': total,
        if (slump.isNotEmpty) 'slump': slump,
        if (pouringMethod.isNotEmpty) 'pouringMethod': pouringMethod,
      };

  factory SpecimenPlan.fromJson(Map<String, dynamic> j) => SpecimenPlan(
        mixNo: _t(j['mixNo']),
        breaks: [for (final b in (j['breaks'] as List? ?? const [])) '$b'],
        size: j['size'] == null ? null : '${j['size']}',
        total: (j['total'] as num?)?.toInt(),
        slump: _t(j['slump']),
        pouringMethod: _t(j['pouringMethod']),
      );
}

String _t(Object? v) {
  if (v == null || v is Map || v is List || v is bool) return '';
  final s = '$v'.trim();
  return s.toLowerCase() == 'null' ? '' : s;
}

String mixNoKey(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');

const _maxSpecimens = 30;

const _holdWord = r'(?:holds?|held|h)';
const _dayWord = r'(?:days?|d)';

// "2 at 28 days", "2 cylinders 28 days", "1 @ 7d", "2 x 28 days", "2-28 days"
final _countAge = RegExp(
  r'(?<!\d)(\d{1,2})(?:\s*(?:cylinders?|cyls?\.?|specimens?|beams?)\s*(?:(?:at|@|x|-)\s*)?|\s*(?:at|@|x|-)\s*|\s+)(\d{1,3})\s*-?\s*(?:days?|d)\b',
  caseSensitive: false,
);
// "2 at 28", "1 @ 7" (no unit written)
final _countAgeBare = RegExp(r'(\d{1,2})\s*(?:cylinders?|cyls?\.?|specimens?)?\s*(?:at|@)\s*(\d{1,3})\b(?!\s*(?:am|pm|:))', caseSensitive: false);
// "2 hold", "2 cylinders hold", "1 H", "2 at hold"
final _countHold = RegExp('(\\d{1,2})\\s*(?:cylinders?|cyls?\\.?|specimens?)?\\s*(?:(?:at|@)\\s*)?$_holdWord\\b', caseSensitive: false);
// "28 days: 2", "7 day - 1"
final _ageCount = RegExp('(?<![\\d@])(\\d{1,3})\\s*-?\\s*$_dayWord\\s*[:\\-]\\s*(\\d{1,2})\\b', caseSensitive: false);
final _holdCount = RegExp('\\b$_holdWord\\s*[:\\-]\\s*(\\d{1,2})\\b', caseSensitive: false);

/// Break list from a break schedule text, or null when no schedule is found.
/// Clauses are read left to right; each gives a count and an age or hold.
List<String>? parseBreakSchedule(String text) {
  if (text.trim().isEmpty) return null;
  final t = text.replaceAll('\u00d7', 'x');
  final hits = <(int, int, List<String>)>[];
  void take(RegExp re, String Function(RegExpMatch m) age, int Function(RegExpMatch m) count) {
    for (final m in re.allMatches(t)) {
      if (hits.any((h) => m.start < h.$2 && m.end > h.$1)) continue;
      final n = count(m);
      if (n <= 0 || n > _maxSpecimens) continue;
      hits.add((m.start, m.end, List.filled(n, age(m))));
    }
  }

  take(_countAge, (m) => '${int.parse(m.group(2)!)}', (m) => int.parse(m.group(1)!));
  take(_countHold, (m) => 'H', (m) => int.parse(m.group(1)!));
  take(_countAgeBare, (m) => '${int.parse(m.group(2)!)}', (m) => int.parse(m.group(1)!));
  if (hits.isEmpty) {
    take(_ageCount, (m) => '${int.parse(m.group(1)!)}', (m) => int.parse(m.group(2)!));
    take(_holdCount, (m) => 'H', (m) => int.parse(m.group(1)!));
  }
  if (hits.isEmpty) return null;
  hits.sort((a, b) => a.$1.compareTo(b.$1));
  final out = <String>[for (final h in hits) ...h.$3];
  if (out.isEmpty || out.length > _maxSpecimens) return null;
  return out;
}

/// Specimen size only when the text says it: 6x12, 4x8, or beams (beams
/// only when the text does not also talk about cylinders).
String? parseSpecimenSize(String text) {
  final t = text.toLowerCase().replaceAll('\u00d7', 'x');
  final found = <String>{};
  if (RegExp(r'\b6\s*(?:x|by)\s*12\b').hasMatch(t)) found.add('6x12');
  if (RegExp(r'\b4\s*(?:x|by)\s*8\b').hasMatch(t)) found.add('4x8');
  if (RegExp(r'\bbeams?\b').hasMatch(t) && !RegExp(r'\bcylinders?\b|\bcyls?\b').hasMatch(t)) found.add('Beams');
  return found.length == 1 ? found.first : null;
}

int? _int(Object? v) {
  final s = _t(v);
  if (s.isEmpty) return null;
  final m = RegExp(r'\d+').firstMatch(s);
  return m == null ? null : int.tryParse(m.group(0)!);
}

SpecimenPlan? _planFromTexts(List<String> texts, {String mixNo = '', int? total, String slump = '', String pouringMethod = ''}) {
  List<String>? breaks;
  for (final x in texts) {
    breaks = parseBreakSchedule(x);
    if (breaks != null) break;
  }
  if (breaks == null) return null;
  // A stated total that disagrees with the schedule: don't guess.
  if (total != null && total > 0 && total != breaks.length) return null;
  String? size;
  for (final x in texts) {
    size = parseSpecimenSize(x);
    if (size != null) break;
  }
  return SpecimenPlan(mixNo: mixNo, breaks: breaks, size: size, total: total, slump: slump, pouringMethod: pouringMethod);
}

final _mixLine = RegExp(r'mix\s*(?:no\.?|id|design(?:\s*no\.?)?|#)?\s*[:#]?\s*([A-Za-z]*\d[A-Za-z0-9\-/.]*)', caseSensitive: false);
String _mixInLine(String line) {
  final m = _mixLine.firstMatch(line);
  return m == null ? '' : m.group(1)!;
}

final _totalLine = RegExp(r'total\s*(?:number\s*of\s*)?cylinders\s*(?:to\s*be\s*fabricated)?\s*[:\-]?\s*(\d{1,2})', caseSensitive: false);
int? _totalInLine(String line) {
  final m = _totalLine.firstMatch(line);
  return m == null ? null : int.tryParse(m.group(1)!);
}

/// Plans from one work order row ({details, work_instructions}).
/// material_test_requests first; work_instructions only when no request
/// gives a schedule.
List<SpecimenPlan> specimenPlansFromWorkOrder(Map<String, dynamic> row) {
  final out = <SpecimenPlan>[];
  var details = row['details'];
  if (details is String && details.trim().isNotEmpty) {
    try {
      details = jsonDecode(details);
    } catch (_) {
      details = null;
    }
  }
  final reqs = details is Map ? details['material_test_requests'] : null;
  if (reqs is List) {
    for (final r in reqs) {
      if (r is! Map) continue;
      final pn = r['pour_notification'];
      final texts = <String>[
        _t(r['cylinder_break_schedule']),
        _t(r['break_schedule']),
        _t(r['remarks']),
      ];
      final pnMix = pn is Map ? (_t(pn['mix_design_no']).isNotEmpty ? _t(pn['mix_design_no']) : _t(pn['mix_no'])) : '';
      final p = _planFromTexts(
        texts,
        mixNo: _t(r['mix_no']).isNotEmpty ? _t(r['mix_no']) : pnMix,
        total: _int(r['total_cylinders']),
        slump: _t(r['slump']).isNotEmpty ? _t(r['slump']) : (pn is Map ? _t(pn['slump']) : ''),
        pouringMethod: pn is Map ? _t(pn['pouring_method']) : '',
      );
      if (p == null) continue;
      p.size ??= parseSpecimenSize([_t(r['cylinder_size']), _t(r['specimen_size'])].join(' '));
      out.add(p);
    }
  }
  if (out.isNotEmpty) return out;
  final wi = _t(row['work_instructions']);
  if (wi.isEmpty) return out;
  // One plan per line that carries a schedule (a line names its mix).
  for (final line in wi.split(RegExp(r'[\r\n]+'))) {
    final p = _planFromTexts([line], mixNo: _mixInLine(line), total: _totalInLine(line));
    if (p != null) out.add(p);
  }
  if (out.isEmpty) {
    final p = _planFromTexts([wi], mixNo: _mixInLine(wi), total: _totalInLine(wi));
    if (p != null) out.add(p);
  }
  return out;
}

/// The plan for a sample whose mix ID is [mixId] ('' when none yet).
/// - mix known: the plan of the request with that mix number; when no
///   request names that mix, only a single agreed schedule across requests.
/// - mix unknown: the one schedule when only one request has cylinder info
///   or every request shares the same schedule; conflicting schedules with
///   no mix to match = null (never guessed).
SpecimenPlan? specimenPlanFor(List<SpecimenPlan> plans, String mixId) {
  if (plans.isEmpty) return null;
  final key = mixNoKey(mixId);
  if (key.isNotEmpty) {
    final hits = [for (final p in plans) if (mixNoKey(p.mixNo) == key) p];
    if (hits.isNotEmpty) {
      return hits.every((p) => p.sameAs(hits.first)) ? hits.first : null;
    }
  }
  return plans.every((p) => p.sameAs(plans.first)) ? plans.first : null;
}
