import 'dart:convert';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models.dart';

/// Calls the hub's existing `read-ticket` function (the same one the other
/// MERK apps use). The AI key never leaves the hub; the app only sends the
/// picture with the signed-in session.
class TicketReader {
  TicketReader({this.invoke});
  final Future<FunctionResponse> Function(Map<String, dynamic> body)? invoke;

  Future<Map<String, dynamic>> read({required Uint8List bytes, required String mime, String filename = 'document.jpg', String kind = 'mix_design'}) async {
    if (bytes.isEmpty) throw StateError('empty');
    final body = {'kind': kind, 'filename': filename, 'mime': mime, 'bytes_base64': base64Encode(bytes)};
    FunctionResponse res;
    try {
      res = invoke != null ? await invoke!(body) : await Supabase.instance.client.functions.invoke('read-ticket', body: body);
    } on FunctionException catch (e) {
      res = FunctionResponse(data: e.details, status: e.status);
    }
    if (res.status == 401 || res.status == 403) throw StateError('sign_in');
    if (res.status == 503) throw StateError('not_configured');
    if (res.status < 200 || res.status >= 300) throw StateError('read_failed');
    final data = res.data;
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    throw StateError('read_failed');
  }
}

String readErrorText(Object e) {
  final t = '$e';
  if (t.contains('sign_in')) return 'Sign in to Master in Settings to read documents.';
  if (t.contains('not_configured')) return "The document reader isn't set up on the hub yet.";
  if (t.contains('pdf_failed')) return "Couldn't open that PDF. Try a photo of it.";
  if (t.toLowerCase().contains('socket') || t.toLowerCase().contains('network') || t.toLowerCase().contains('connection')) {
    return 'No signal. Try reading it again when signal is back.';
  }
  return "Couldn't read that document. Type the fields instead.";
}

Map<String, dynamic> readFields(Map<String, dynamic> result) =>
    result['fields'] is Map ? Map<String, dynamic>.from(result['fields'] as Map) : <String, dynamic>{};

String _str(dynamic v) {
  if (v == null) return '';
  if (v is num) return v == v.roundToDouble() ? v.toInt().toString() : v.toString();
  return '$v'.trim();
}

String _first(Map<String, dynamic> f, List<String> keys) {
  for (final k in keys) {
    final v = _str(f[k]);
    if (v.isNotEmpty && v.toLowerCase() != 'null') return v;
  }
  return '';
}

/// Read keys the hub returns today, plus names a later concrete prompt may
/// add. A field the reader did not return stays blank: never invented.
const mixReadAliases = <String, List<String>>{
  'official_name': ['official_mix_name', 'mix_name', 'mix_description', 'product_description', 'description'],
  'mix_id': ['mix_id', 'mix_design_number', 'mix_number', 'mix_code'],
  'supplier': ['producer', 'supplier', 'ready_mix_supplier'],
  'batch_plant': ['batch_plant', 'plant', 'plant_name'],
  'design_strength_psi': ['design_strength_psi', 'compressive_strength_psi', 'strength_psi', 'fc_psi'],
  'required_strength_psi': ['required_strength_psi', 'fcr_psi'],
  'acceptance_age_days': ['acceptance_age_days', 'design_age_days', 'test_age_days'],
  'unit_weight_pcf': ['unit_weight_pcf', 'design_unit_weight_pcf', 'plastic_unit_weight_pcf'],
  'slump_min_in': ['slump_min_in', 'slump_min'],
  'slump_max_in': ['slump_max_in', 'slump_max'],
  'air_min_pct': ['air_min_percent', 'air_content_min_percent', 'air_min_pct'],
  'air_max_pct': ['air_max_percent', 'air_content_max_percent', 'air_max_pct'],
  'wc_ratio': ['wc_ratio', 'w_cm_ratio', 'water_cementitious_ratio', 'water_cement_ratio'],
  'cement_factor': ['cement_factor', 'cement_factor_sacks', 'sacks_per_yard'],
  'source_date': ['mix_design_date', 'approval_date', 'source_date'],
  'revision': ['mix_revision', 'revision'],
  'approval_ref': ['approval_ref', 'approval_reference', 'submittal_number', 'specification_reference'],
};

String materialsText(Map<String, dynamic> result) {
  final parts = <String>[];
  final mats = result['materials'];
  if (mats is List) {
    for (final m in mats) {
      if (m is! Map) continue;
      final name = _str(m['name']);
      final w = _str(m['design_per_yard_lb'] ?? m['target_lb']);
      if (name.isEmpty) continue;
      parts.add(w.isEmpty ? name : '$name $w lb');
    }
  }
  final ads = result['admixtures'];
  if (ads is List) {
    for (final a in ads) {
      if (a is! Map) continue;
      final name = _str(a['name']);
      final v = _str(a['design_per_yard']);
      final u = _str(a['unit']);
      if (name.isEmpty) continue;
      parts.add(v.isEmpty ? name : '$name $v${u.isEmpty ? '' : ' $u'}');
    }
  }
  return parts.join(' · ');
}

/// Mix fields from a mix design read. The nickname is never touched.
Map<String, String> mixFieldsFromRead(Map<String, dynamic> result, {bool isMixDesign = true}) {
  final f = readFields(result);
  final out = <String, String>{};
  for (final e in mixReadAliases.entries) {
    var keys = e.value;
    if (e.key == 'source_date' && isMixDesign) keys = [...keys, 'date'];
    final v = _first(f, keys);
    if (v.isNotEmpty) out[e.key] = v;
  }
  if (isMixDesign) {
    // Read fields with no mix slot (target slump / air, cementitious content,
    // aggregate size, cement type, ...) are kept as read so the hub gets them.
    final used = {for (final v in mixReadAliases.values) ...v, 'date'};
    f.forEach((k, v) {
      if (used.contains(k) || out.containsKey(k)) return;
      final t = _str(v);
      if (t.isNotEmpty && t.toLowerCase() != 'null' && v is! Map && v is! List) out[k] = t;
    });
  }
  final mt = materialsText(result);
  if (mt.isNotEmpty) out['materials_text'] = mt;
  return out;
}

/// Fill only blank fields of [target] from [read].
int fillBlank(Map<String, String> target, Map<String, String> read) {
  var n = 0;
  for (final e in read.entries) {
    if ((target[e.key] ?? '').trim().isEmpty && e.value.trim().isNotEmpty) {
      target[e.key] = e.value;
      n++;
    }
  }
  return n;
}

/// "7:24 AM", "07:24", "0724", "7:24:10 PM" on a YYYY-MM-DD (or M/D/YY) date.
DateTime? parseTicketDateTime(String date, String time, {DateTime? fallbackDay}) {
  DateTime? day;
  final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(date.trim());
  final us = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{2,4})').firstMatch(date.trim());
  if (iso != null) {
    day = DateTime(int.parse(iso[1]!), int.parse(iso[2]!), int.parse(iso[3]!));
  } else if (us != null) {
    var y = int.parse(us[3]!);
    if (y < 100) y += 2000;
    day = DateTime(y, int.parse(us[1]!), int.parse(us[2]!));
  } else {
    day = fallbackDay;
  }
  if (day == null) return null;
  final t = time.trim().toUpperCase();
  final m = RegExp(r'^(\d{1,2}):?(\d{2})(?::\d{2})?\s*(AM|PM|A|P)?').firstMatch(t);
  if (m == null) return null;
  var h = int.parse(m[1]!);
  final min = int.parse(m[2]!);
  final ap = m[3];
  if (ap != null) {
    if (ap.startsWith('P') && h < 12) h += 12;
    if (ap.startsWith('A') && h == 12) h = 0;
  }
  if (h > 23 || min > 59) return null;
  return DateTime(day.year, day.month, day.day, h, min);
}

/// Truck ticket onto a sample: fills blanks only. Returns how many fields
/// were filled. Links a saved mix with the same Mix ID when there is one.
/// A ticket whose Mix ID differs from the sample's mix replaces that mix
/// (see [ticketMixReplacedNote]).
int applyTicketToSample(FieldSample s, Map<String, dynamic> result, {required DateTime dayDate, List<SavedMix> mixes = const []}) {
  final f = readFields(result);
  var n = 0;
  s.ticketRead = {
    'read_at': DateTime.now().toIso8601String(),
    'kind': result['kind'] ?? 'concrete_ticket',
    'fields': {for (final e in f.entries) if (e.value != null) e.key: e.value},
    if (result['materials'] is List) 'materials': result['materials'],
    if (result['admixtures'] is List) 'admixtures': result['admixtures'],
  };
  final truck = _first(f, ['truck_number', 'truck', 'truck_no']);
  if (s.truck.trim().isEmpty && truck.isNotEmpty) {
    s.truck = truck;
    n++;
  }
  final load = _first(f, ['load_number', 'load', 'load_no']);
  if (s.load.trim().isEmpty && load.isNotEmpty) {
    s.load = load;
    n++;
  }
  // Prefer time_batched. Fall back to time_loaded when batch time is blank
  // so tickets that only print a loaded/leave time still fill Date batched.
  // When both are present, time_batched wins (Leave Plant must not replace it).
  final when = parseTicketDateTime(_first(f, ['date']), _first(f, ['time_batched', 'batch_time', 'time_loaded']), fallbackDay: dayDate);
  if (s.batchedAt == null && when != null) {
    s.batchedAt = when;
    n++;
  }
  final arrived = parseTicketDateTime(_first(f, ['date']), _first(f, ['time_arrived', 'arrived', 'time_arrival']), fallbackDay: dayDate);
  if (s.times[TruckTime.arrived] == null && arrived != null) {
    s.times[TruckTime.arrived] = arrived;
    n++;
  }
  final mixId = _first(f, ['mix_id', 'mix_design_number', 'mix_number']);
  // A ticket for a different mix replaces the mix on the sample (it is
  // usually one copied from the last sample). Never kept silently.
  final oldMixId = (s.mix['mix_id'] ?? '').trim();
  if (mixId.isNotEmpty && oldMixId.isNotEmpty && oldMixId.toLowerCase() != mixId.toLowerCase()) {
    s.mixRefId = null;
    s.mix = {};
    s.mixNickname = '';
    s.mixMaterials = [];
    s.photos.removeWhere((p) => p.kind == 'mix_design');
    s.carried.removeWhere((k, _) => k.startsWith('mix:') || k == 'mixMaterials' || k == 'mix');
    s.info.remove('mix');
    s.ticketRead['mix_replaced'] = {'from': oldMixId, 'to': mixId};
    n++;
  }
  if (s.mixRefId == null && mixId.isNotEmpty) {
    for (final m in mixes) {
      if (m.mixId.toLowerCase() == mixId.toLowerCase()) {
        s.mixRefId = m.id;
        s.mix = Map.of(m.fields);
        s.mixNickname = m.nickname;
        s.mixMaterials = [...m.materials];
        s.photos.removeWhere((p) => p.kind == 'mix_design');
        if (m.photoPath.isNotEmpty) {
          s.photos.add(FieldPhoto(id: newFieldId(), kind: 'mix_design', path: m.photoPath, name: m.sourceFile.isEmpty ? 'mix_design.jpg' : m.sourceFile));
        }
        n++;
        break;
      }
    }
  }
  n += fillBlank(s.mix, mixFieldsFromRead(result, isMixDesign: false)
    ..remove('source_date')
    ..remove('materials_text'));
  return n;
}

/// "Ticket mix 4SP3410A replaced the carried mix 3SP2000." after a read, or null.
String? ticketMixReplacedNote(FieldSample s) {
  final r = s.ticketRead['mix_replaced'];
  if (r is! Map) return null;
  return 'Ticket mix ${r['to']} replaced mix ${r['from']}.';
}
