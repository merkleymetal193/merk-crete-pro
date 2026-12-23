import 'models.dart';

enum InfoKind { text, number, tall, time, date }

class InfoField {
  const InfoField(this.key, this.label, {this.kind = InfoKind.text, this.pair = false});
  final String key;
  final String label;
  final InfoKind kind;

  /// Shown two to a row (as in the storyboard).
  final bool pair;
}

class InfoSection {
  const InfoSection(this.title, this.fields);
  final String title;
  final List<InfoField> fields;
}

/// Every lab-form field, plain labels, in lab-form order.
const infoSections = <InfoSection>[
  InfoSection('Site & product', [
    InfoField('field_sample_id', 'Field sample ID'),
    InfoField('ticket', 'Ticket', pair: true),
    InfoField('truck', 'Truck', pair: true),
    InfoField('load_number', 'Load number', pair: true),
    InfoField('weather', 'Weather', pair: true),
    InfoField('spec_group', 'Specification group'),
    InfoField('specification', 'Specification'),
    InfoField('general_location', 'General location'),
    InfoField('sampling_location', 'Sampling location'),
    // sampling_method chips are drawn here by the screen.
    InfoField('sampled_by', 'Sampled by'),
    InfoField('contractor', 'Contractor'),
    InfoField('supplier', 'Supplier', pair: true),
    InfoField('plant', 'Plant', pair: true),
    InfoField('mix', 'Mix'),
  ]),
  InfoSection('Batch & design', [
    InfoField('date_batched', 'Date batched', kind: InfoKind.date, pair: true),
    InfoField('time_batched', 'Time batched', kind: InfoKind.time, pair: true),
    InfoField('design_strength_psi', 'Design strength (psi)', kind: InfoKind.number, pair: true),
    InfoField('required_strength_psi', 'Required strength (psi)', kind: InfoKind.number, pair: true),
    InfoField('acceptance_age_days', 'Acceptance age (days)', kind: InfoKind.number, pair: true),
    InfoField('design_unit_weight_pcf', 'Design unit weight (pcf)', kind: InfoKind.number, pair: true),
    InfoField('design_slump_min_in', 'Design slump min (in)', kind: InfoKind.number, pair: true),
    InfoField('design_slump_max_in', 'Design slump max (in)', kind: InfoKind.number, pair: true),
    InfoField('design_air_min_pct', 'Design air min (%)', kind: InfoKind.number, pair: true),
    InfoField('design_air_max_pct', 'Design air max (%)', kind: InfoKind.number, pair: true),
    InfoField('cement_factor', 'Cement factor (sk/yd³)', kind: InfoKind.number, pair: true),
    InfoField('wc_ratio', 'Water-cement ratio', kind: InfoKind.number, pair: true),
  ]),
  InfoSection('Times & quantities', [
    InfoField('date_cast', 'Date cast', kind: InfoKind.date, pair: true),
    InfoField('time_sampled', 'Time sampled', kind: InfoKind.time, pair: true),
    InfoField('time_placed', 'Time placed', kind: InfoKind.time, pair: true),
    InfoField('time_in_truck_min', 'Time in truck (min)', kind: InfoKind.number, pair: true),
    InfoField('batch_size_yd3', 'Batch size (yd³)', kind: InfoKind.number, pair: true),
    InfoField('cumulative_yd3', 'Cumulative yd³ placed', kind: InfoKind.number, pair: true),
    InfoField('batch_weight_lb', 'Total batch weight (lb)', kind: InfoKind.number),
  ]),
  InfoSection('Field data', [
    InfoField('relative_yield', 'Relative yield', kind: InfoKind.number, pair: true),
    InfoField('yield_yd3', 'Yield (yd³)', kind: InfoKind.number, pair: true),
    InfoField('water_before_gal', 'Water added before test (gal)', kind: InfoKind.number, pair: true),
    InfoField('water_after_gal', 'Water added after test (gal)', kind: InfoKind.number),
  ]),
  InfoSection('Remarks & storage', [
    InfoField('sample_remarks', 'Sample remarks', kind: InfoKind.tall),
    InfoField('specimens_storage', 'Specimens storage location'),
    InfoField('site_cured_storage', 'Site cured storage location'),
  ]),
  InfoSection('Test specimens', [
    InfoField('test_method', 'Test method'),
    // size chips, number of specimens and break schedule are drawn by the screen.
  ]),
];

const samplingMethods = ['Chute', 'Cored', 'Cored from structure', 'Existing Slab', 'Hose', 'Loader Bucket', 'On Site Mixer', 'Panel'];
const specimenSizes = ['4x8', '6x12', 'Beams'];

/// Defaults that are the same on every sample until changed.
const infoDefaults = {
  'slump_method': 'ASTM C143',
  'air_method': 'ASTM C231 Pressure',
  'test_method': 'ASTM C39 Compressive strength',
  'specification': 'General Concrete',
};

/// Fields copied from the previous sample of the same day when a new sample
/// starts (the inspector can type over any of them).
const stickyInfoKeys = [
  'weather', 'spec_group', 'specification', 'general_location', 'sampled_by', 'contractor',
  'slump_cone', 'thermometer', 'test_method', 'slump_method', 'air_method', 'specimens_storage', 'site_cured_storage',
  'sampling_method',
];

/// Mix field keys (saved mix) -> Test Info keys.
const mixToInfo = {
  'supplier': 'supplier',
  'batch_plant': 'plant',
  'design_strength_psi': 'design_strength_psi',
  'required_strength_psi': 'required_strength_psi',
  'acceptance_age_days': 'acceptance_age_days',
  'unit_weight_pcf': 'design_unit_weight_pcf',
  'slump_min_in': 'design_slump_min_in',
  'slump_max_in': 'design_slump_max_in',
  'air_min_pct': 'design_air_min_pct',
  'air_max_pct': 'design_air_max_pct',
  'cement_factor': 'cement_factor',
  'wc_ratio': 'wc_ratio',
};


/// The value shown in Test Info: what the inspector typed, else what the
/// sample, its mix or its ticket already knows. Never invented.
String autoInfo(FieldSample s, String key, {required FieldDay day, String measureCode = ''}) {
  String m(String k) => (s.mix[k] ?? '').trim();
  String tk(String k) {
    final f = s.ticketRead['fields'];
    if (f is Map && f[k] != null) {
      final v = f[k];
      if (v is num) return v == v.roundToDouble() ? v.toInt().toString() : '$v';
      final t = '$v'.trim();
      return t.toLowerCase() == 'null' ? '' : t;
    }
    return '';
  }

  switch (key) {
    case 'field_sample_id':
      // 1.0.0+22 (Chris, Dec 23): the plain sample number (1, 2, ...). A typed
      // Field sample ID is kept as typed (effectiveInfo returns it first).
      return '${s.number}';
    case 'ticket':
      return tk('ticket_number');
    case 'truck':
      return s.truck;
    case 'load_number':
      return s.load;
    case 'contractor':
      return day.contractor.trim().isNotEmpty ? day.contractor : tk('contractor');
    case 'sampling_location':
      return s.placement;
    case 'supplier':
      // This load's ticket first (what actually delivered), then the mix.
      final t = tk('supplier').isNotEmpty ? tk('supplier') : (tk('ready_mix_supplier').isNotEmpty ? tk('ready_mix_supplier') : tk('producer'));
      return t.isNotEmpty ? t : m('supplier');
    case 'plant':
      final batch = tk('batch_plant');
      if (batch.isNotEmpty) return batch;
      final combined = _joinPlant(tk('plant'), tk('plant_name'));
      return combined.isNotEmpty ? combined : m('batch_plant');
    case 'wc_ratio':
      final before = double.tryParse((s.info['water_before_gal'] ?? '').replaceAll(',', '').trim()) ?? 0;
      final after = double.tryParse((s.info['water_after_gal'] ?? '').replaceAll(',', '').trim()) ?? 0;
      final r = ticketWcRatio(s.ticketRead, waterBeforeGal: before, waterAfterGal: after);
      if (r != null) return r.toStringAsFixed(3);
      return m('wc_ratio');
    case 'mix':
      final id = m('mix_id');
      final name = m('official_name');
      if (id.isEmpty && name.isEmpty) {
        final t = tk('mix_id').isNotEmpty ? tk('mix_id') : tk('mix_design_number');
        return t;
      }
      return [id, if (name.toLowerCase() != id.toLowerCase()) name].where((x) => x.isNotEmpty).join(' · ');
    case 'date_batched':
      return s.batchedAt == null ? '' : mdy(s.batchedAt!);
    case 'time_batched':
      return s.batchedAt == null ? '' : hm(s.batchedAt!);
    case 'air_meter':
    case 'uw_measure':
      return measureCode;
    case 'date_cast':
      final c = effectiveCastAt(s);
      // 1.0.0+22 (Chris, Dec 23): before Specimens cast is stamped, Date cast
      // shows the Sampled date (as builds +1 to +15 did). Only this date; the
      // cast time itself stays blank everywhere (effectiveCastAt unchanged).
      if (c == null) {
        final t = s.times[TruckTime.sampled];
        return t == null ? '' : mdy(t);
      }
      return mdy(c);
    case 'time_sampled':
      final t = s.times[TruckTime.sampled];
      return t == null ? '' : hm(t);
    case 'time_placed':
      final t = s.times[TruckTime.placed];
      return t == null ? '' : hm(t);
    case 'time_in_truck_min':
      final p = s.times[TruckTime.placed];
      final b = s.batchedAt;
      if (p == null || b == null) return '';
      final mins = p.difference(b).inMinutes;
      return mins < 0 ? '' : '$mins';
    case 'batch_size_yd3':
      return tk('cubic_yards');
    case 'cumulative_yd3':
      return tk('cumulative_yards');
    case 'measured_slump_in':
      return s.results[ResultField.slump] ?? '';
    case 'air_content_pct':
      return s.results[ResultField.air] ?? '';
    case 'air_temp_f':
      return s.results[ResultField.ambient] ?? '';
    case 'concrete_temp_f':
      return s.results[ResultField.concrete] ?? '';
    case 'unit_weight_pcf':
      return s.unitWeightText;
    case 'batch_weight_lb':
      final w = ticketBatchWeightLb(s.ticketRead);
      return w == null ? '' : _num(w, 0);
    case 'yield_yd3':
      // ASTM C138 idea: yield = total batch weight / measured unit weight,
      // in ft³, then / 27 for yd³. Water added at the site before the test
      // (Test Info, gallons) is part of the batch.
      final w = double.tryParse(effectiveInfo(s, 'batch_weight_lb', day: day).replaceAll(',', '').trim());
      // The unit weight as shown (0.1 pcf), so anyone redoing it agrees.
      final uw = double.tryParse(s.unitWeightText);
      if (w == null || w <= 0 || uw == null || uw <= 0) return '';
      final waterGal = double.tryParse((s.info['water_before_gal'] ?? '').replaceAll(',', '').trim()) ?? 0;
      return ((w + waterGal * 8.33) / uw / 27).toStringAsFixed(2);
    case 'relative_yield':
      final y = double.tryParse(effectiveInfo(s, 'yield_yd3', day: day).replaceAll(',', '').trim());
      final b = double.tryParse(effectiveInfo(s, 'batch_size_yd3', day: day).replaceAll(',', '').trim());
      if (y == null || b == null || b <= 0) return '';
      return (y / b).toStringAsFixed(2);
    case 'specimens_count':
      return '${s.breaks.length}';
  }
  for (final e in mixToInfo.entries) {
    if (e.value == key) return m(e.key);
  }
  return infoDefaults[key] ?? '';
}

/// Keys whose value lives on the sample itself (typing in Test Info writes
/// straight back to the Sample page, one source of truth).
const linkedInfoKeys = {
  'truck', 'load_number', 'measured_slump_in', 'air_content_pct', 'air_temp_f', 'concrete_temp_f',
};

/// Keys that are times / dates taken from the timeline or ticket; tapped to
/// edit with number input.
const timeInfoKeys = {'date_batched', 'time_batched', 'date_cast', 'time_sampled', 'time_placed'};

/// Shown in Test Info but always worked out from the Sample page (the unit
/// weight comes from gross, tare and volume), so the two never disagree.
const computedInfoKeys = {'unit_weight_pcf'};

String _num(double v, int places) => v == v.roundToDouble() && places == 0 ? v.toInt().toString() : v.toStringAsFixed(places);

/// The load's total batched weight from the truck ticket: the printed total
/// if there is one, else the sum of every printed batch weight (water
/// included). Null when a weight or the water unit is missing: never guessed.
///
/// - Admixtures (fluid ounces) are left out: a line is skipped when its unit
///   is oz/floz, or its id says admixture, or (no unit) its name is an
///   admixture name. Fly ash "Type F/C", slag and cement are always kept.
/// - Water is only the real water line (id 'water', or a name that is just
///   "water"), never a line that merely mentions water ("Water reducer").
double? ticketBatchWeightLb(Map<String, dynamic> ticketRead) {
  final f = ticketRead['fields'];
  double? n(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}'.replaceAll(',', '').trim());
  if (f is Map) {
    final total = n(f['total_batch_weight_lb']);
    if (total != null && total > 0) return total;
  }
  final mats = ticketRead['materials'];
  if (mats is! List || mats.isEmpty) return null;
  final admixName = RegExp(r'c-?\s?494|c-?\s?260|admix|hrwr|water\s*reduc|retard|acceler|air\s*ent|\baea\b|plasticiz|^\s*type\s?[a-g]\s*$', caseSensitive: false);
  final cementitious = RegExp(r'ash|cement|slag|pozz|silica|sand|rock|agg|stone|gravel|orca', caseSensitive: false);
  final waterName = RegExp(r'^\s*(batch(ed)?\s+)?water[g]?(\s+(batched|total|lb|lbs|gal|gals))?\s*$', caseSensitive: false);
  var solids = 0.0;
  var any = false;
  double? waterAmt;
  String waterUnit = '';
  for (final m in mats) {
    if (m is! Map) continue;
    final name = '${m['name'] ?? ''}';
    final id = '${m['id'] ?? ''}'.toLowerCase();
    final unit = '${m['unit'] ?? ''}'.toLowerCase().trim();
    final isWater = id == 'water' || waterName.hasMatch(name);
    if (!isWater) {
      if (unit.contains('oz') || id.contains('admix')) continue;
      if (unit.isEmpty && admixName.hasMatch(name) && !cementitious.hasMatch(name)) continue;
    }
    final a = n(m['actual_lb']);
    if (isWater) {
      if (a != null) {
        waterAmt = a;
        waterUnit = unit;
      }
      continue;
    }
    if (a == null) return null; // a material without its weight: can't add it up
    if (unit.startsWith('gal')) return null; // a non-water liquid in gallons: can't weigh it
    solids += a;
    any = true;
  }
  if (!any) return null;
  double? waterLb;
  if (waterAmt != null && waterUnit.startsWith('gal')) {
    waterLb = waterAmt * 8.33;
  } else if (waterAmt != null && waterUnit.startsWith('lb')) {
    waterLb = waterAmt;
  } else if (f is Map) {
    // No unit on the water line: only the ticket's labelled water fields count.
    final wl = n(f['water_batched_lb']);
    final wg = n(f['water_batched_gal']);
    if (wl != null) {
      waterLb = wl;
    } else if (wg != null) {
      waterLb = wg * 8.33;
    }
  }
  if (waterLb == null) return null;
  return solids + waterLb;
}


String _joinPlant(String plant, String name) {
  if (plant.isEmpty) return name;
  if (name.isEmpty) return plant;
  final a = plant.toLowerCase();
  final b = name.toLowerCase();
  if (a.contains(b) || b.contains(a)) return plant.length >= name.length ? plant : name;
  return '$plant $name';
}

bool _isCementitious(Map m) {
  final id = '${m['id'] ?? ''}'.toLowerCase().trim();
  final name = '${m['name'] ?? ''}';
  if (id == 'cement' || id == 'fly_ash' || id == 'flyash' || id == 'slag' || id == 'silica' || id == 'silica_fume' || id == 'pozzolan') {
    return true;
  }
  return RegExp(r'cement|fly\s*-?\s*ash|flyash|\bslag\b|silica\s*fume|pozzolan', caseSensitive: false).hasMatch(name);
}

double? _ticketNum(Object? v) {
  if (v is num) return v.toDouble();
  return double.tryParse('${v ?? ''}'.replaceAll(',', '').trim());
}

/// Total cementitious weight (lb) from the ticket: cement, fly ash, slag,
/// silica fume, pozzolan. Null if a cementitious line has no weight.
bool _isTotalCementitious(Map m) {
  final name = '${m['name'] ?? ''}'.toLowerCase();
  final id = '${m['id'] ?? ''}'.toLowerCase();
  return (name.contains('total') && name.contains('cementitious')) ||
      id == 'total_cementitious' ||
      id == 'cementitious_total';
}

double? ticketCementitiousLb(Map<String, dynamic> ticketRead) {
  final mats = ticketRead['materials'];
  if (mats is! List || mats.isEmpty) return null;
  // A printed "Total cementitious" summary is the load total; do not also
  // add the cement / fly ash lines that make it up.
  for (final m in mats) {
    if (m is! Map || !_isTotalCementitious(m)) continue;
    final a = _ticketNum(m['actual_lb']);
    if (a != null && a > 0) return a;
  }
  var total = 0.0;
  var any = false;
  for (final m in mats) {
    if (m is! Map || !_isCementitious(m) || _isTotalCementitious(m)) continue;
    final a = _ticketNum(m['actual_lb']);
    if (a == null) return null;
    total += a;
    any = true;
  }
  if (!any || total <= 0) return null;
  return total;
}

double? _fieldWaterLb(Map f, List<String> galKeys, List<String> lbKeys) {
  for (final k in lbKeys) {
    final v = _ticketNum(f[k]);
    if (v != null) return v;
  }
  for (final k in galKeys) {
    final v = _ticketNum(f[k]);
    if (v != null) return v * 8.33;
  }
  return null;
}

/// Mix water from the ticket in lb: batched water (labelled field, else the
/// water material line) plus moisture water when the reader returned it.
/// Moisture is omitted when missing, never guessed. [siteGal] is water added
/// at the site (Test Info, before and after the test).
double? ticketMixWaterLb(Map<String, dynamic> ticketRead, {double siteGal = 0}) {
  final f = ticketRead['fields'];
  final fields = f is Map ? f : const <String, dynamic>{};
  double? batched = _fieldWaterLb(fields, const ['water_batched_gal'], const ['water_batched_lb']);
  if (batched == null) {
    final mats = ticketRead['materials'];
    if (mats is List) {
      final waterName = RegExp(r'^\s*(batch(ed)?\s+)?water[g]?(\s+(batched|total|lb|lbs|gal|gals))?\s*$', caseSensitive: false);
      for (final m in mats) {
        if (m is! Map) continue;
        final id = '${m['id'] ?? ''}'.toLowerCase();
        final name = '${m['name'] ?? ''}';
        if (id != 'water' && !waterName.hasMatch(name)) continue;
        final a = _ticketNum(m['actual_lb']);
        if (a == null) continue;
        final unit = '${m['unit'] ?? ''}'.toLowerCase().trim();
        if (unit.startsWith('gal')) {
          batched = a * 8.33;
        } else if (unit.startsWith('lb')) {
          batched = a;
        }
        // No unit: never guessed (same rule as ticketBatchWeightLb).
        break;
      }
    }
  }
  if (batched == null) return null;
  final moisture = _fieldWaterLb(
        fields,
        const ['water_moisture_gal', 'moisture_water_gal', 'water_from_moisture_gal'],
        const ['water_moisture_lb', 'moisture_water_lb', 'water_from_moisture_lb'],
      ) ??
      0;
  return batched + moisture + siteGal * 8.33;
}

/// As-batched / as-placed water-cementitious ratio from the ticket. Null when
/// cementitious weight or batched water is missing. Includes site water when
/// given; missing moisture water is skipped, not invented.
double? ticketWcRatio(Map<String, dynamic> ticketRead, {double waterBeforeGal = 0, double waterAfterGal = 0}) {
  final c = ticketCementitiousLb(ticketRead);
  final w = ticketMixWaterLb(ticketRead, siteGal: waterBeforeGal + waterAfterGal);
  if (c == null || c <= 0 || w == null || w <= 0) return null;
  return w / c;
}

String effectiveInfo(FieldSample s, String key, {required FieldDay day, String measureCode = ''}) {
  if (computedInfoKeys.contains(key)) return autoInfo(s, key, day: day, measureCode: measureCode);
  if (!linkedInfoKeys.contains(key) && !timeInfoKeys.contains(key) && s.info.containsKey(key)) return s.info[key]!;
  return autoInfo(s, key, day: day, measureCode: measureCode);
}

/// Write a Test Info edit. Linked keys go to the sample fields.
void setInfo(FieldSample s, String key, String value) {
  switch (key) {
    case 'truck':
      s.truck = value;
      return;
    case 'load_number':
      s.load = value;
      return;
    case 'measured_slump_in':
      s.results[ResultField.slump] = value;
      return;
    case 'air_content_pct':
      s.results[ResultField.air] = value;
      return;
    case 'air_temp_f':
      s.results[ResultField.ambient] = value;
      return;
    case 'concrete_temp_f':
      s.results[ResultField.concrete] = value;
      return;
  }
  s.info[key] = value;
}

String breaksLabel(FieldSample s) => '${s.specimenSize} - ${s.breaks.join(', ')}';

String specimenCount(FieldSample s) => s.info.containsKey('specimens_count') ? s.info['specimens_count']! : '${s.breaks.length}';


/// Mix fields for "Save ticket to a saved mix" when no ticket was uploaded
/// but the mix was typed in Test Info (the mixToInfo mapping, reversed).
/// Only what Test Info shows is used; nothing is invented. The typed Mix
/// text goes to Mix ID, or is split into Mix ID · official name when it is
/// written that way (as the Mix line shows a saved mix).
Map<String, String> typedMixFields(FieldSample s, {required FieldDay day}) {
  final out = <String, String>{};
  final mixText = effectiveInfo(s, 'mix', day: day).trim();
  if (mixText.isNotEmpty) {
    final parts = mixText.split(' · ');
    out['mix_id'] = parts.first.trim();
    if (parts.length > 1) out['official_name'] = parts.sublist(1).join(' · ').trim();
  }
  for (final e in mixToInfo.entries) {
    final v = effectiveInfo(s, e.value, day: day).trim();
    if (v.isNotEmpty) out[e.key] = v;
  }
  return out;
}
