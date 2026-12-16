import 'models.dart';
import 'send_wo.dart';
import 'test_info.dart';

/// Label for a mix field key (Master Mix form and the hub record).
const mixFieldLabels = {
  'official_name': 'Official mix name',
  'mix_id': 'Mix ID',
  'supplier': 'Producer / supplier',
  'batch_plant': 'Batch plant',
  'design_strength_psi': 'Design strength (psi)',
  'required_strength_psi': 'Required strength (psi)',
  'acceptance_age_days': 'Acceptance age (days)',
  'unit_weight_pcf': 'Specified unit weight (pcf)',
  'slump_min_in': 'Specified slump min (in)',
  'slump_max_in': 'Specified slump max (in)',
  'air_min_pct': 'Specified air min (%)',
  'air_max_pct': 'Specified air max (%)',
  'wc_ratio': 'Water/cementitious ratio',
  'cement_factor': 'Cement factor (sacks/yd³)',
  'materials_text': 'Mix quantities / materials',
  'source_date': 'Source date',
  'revision': 'Mix revision',
  'approval_ref': 'Documented approval / specification reference',
};

String pickupLine(DateTime at) => 'Pickup request sent: confirmed · ${mdy(at)} ${hm(at)}';

Map<String, String> testInfoValues(FieldSample s, FieldDay day, {String measureCode = ''}) {
  final out = <String, String>{};
  for (final sec in infoSections) {
    for (final f in sec.fields) {
      out[f.key] = effectiveInfo(s, f.key, day: day, measureCode: measureCode);
    }
  }
  out['sampling_method'] = s.info['sampling_method'] ?? '';
  out['specimen_size'] = s.specimenSize;
  out['number_of_specimens'] = specimenCount(s);
  out['break_schedule'] = s.breaks.join(', ');
  out['test_group'] = breaksLabel(s);
  return out;
}

String _t(DateTime? d) => d == null ? '' : '${mdy(d)} ${hm(d)}';

/// Plain text sample report (goes to the hub with the record).
String sampleReportText({required FieldProject project, required FieldDay day, required FieldSample s, UwMeasure? measure}) {
  final info = testInfoValues(s, day, measureCode: measure?.code ?? '');
  final b = StringBuffer()
    ..writeln('MERK CRETE PRO · CONCRETE SAMPLE')
    ..writeln(project.name)
    ..writeln([project.number, if (sampleWo(day, s).isNotEmpty) sampleWo(day, s), mdy(day.date)].where((x) => x.isNotEmpty).join(' · '))
    ..writeln(s.name)
    ..writeln()
    ..writeln('SAMPLE')
    ..writeln('Field sample ID: ${info['field_sample_id']}')
    ..writeln('Truck / Load / Ticket: ${s.truck} / ${s.load} / ${info['ticket']}')
    ..writeln('Placement: ${s.placement}')
    ..writeln('Mix: ${[s.mixNickname, s.mix['mix_id'] ?? ''].where((x) => x.trim().isNotEmpty).join(' · ')}')
    ..writeln('Supplier / Plant: ${info['supplier']} / ${info['plant']}')
    ..writeln()
    ..writeln('TIMELINE')
    ..writeln('Batched: ${_t(s.batchedAt)}');
  for (final t in TruckTime.values) {
    b.writeln('${t.label}: ${_t(s.times[t])}');
  }
  b
    ..writeln()
    ..writeln('RESULTS')
    ..writeln('Ambient temp: ${s.results[ResultField.ambient]} °F')
    ..writeln('Concrete temp: ${s.results[ResultField.concrete]} °F')
    ..writeln('Slump: ${s.results[ResultField.slump]} in')
    ..writeln('Air: ${s.results[ResultField.air]} %')
    ..writeln('Unit weight: ${s.unitWeightText} pcf${measure == null ? '' : ' · ${measure.code}'}')
    ..writeln('Yield / Relative yield: ${info['yield_yd3']} / ${info['relative_yield']}')
    ..writeln()
    ..writeln('SPECIMENS')
    ..writeln('Method: ${info['test_method']}')
    ..writeln('Set: ${specimenCount(s)} × ${breaksLabel(s)}')
    ..writeln('Storage: ${info['specimens_storage']}');
  if (day.notes.trim().isNotEmpty) {
    b
      ..writeln()
      ..writeln('DAY NOTES')
      ..writeln(day.notes.trim());
  }
  if (s.pickupConfirmedAt != null) {
    b
      ..writeln()
      ..writeln('PICKUP')
      ..writeln(pickupLine(s.pickupConfirmedAt!));
  }
  return b.toString().trimRight();
}

/// Everything, for the hub / Master.
Map<String, dynamic> sampleHubDetails({
  required FieldProject project,
  required FieldDay day,
  required FieldSample s,
  UwMeasure? measure,
  Map<String, String> photoPaths = const {},
}) {
  final info = testInfoValues(s, day, measureCode: measure?.code ?? '');
  info['field_sample_id'] = sendFieldSampleId(day, s, measureCode: measure?.code ?? '');
  return {
    'schema': 'merk_crete_pro_concrete_sample_v1',
    'source_app': 'MERK Crete Pro',
    'project': {'name': project.name, 'number': project.number},
    'work_order_number': sendWo(day, s),
    'work_date': isoDay(day.date),
    'sample': {
      'id': s.id,
      'number': s.number,
      'name': s.name,
      'field_sample_id': info['field_sample_id'],
      'truck': s.truck,
      'load': s.load,
      'placement': s.placement,
    },
    'mix': {
      'nickname': s.mixNickname,
      'saved_mix_id': s.mixRefId,
      for (final e in s.mix.entries) e.key: e.value,
    },
    'times': {
      'batched': s.batchedAt?.toIso8601String(),
      for (final t in TruckTime.values) t.name: (t == TruckTime.cast ? effectiveCastAt(s) : s.times[t])?.toIso8601String(),
    },
    'results': {
      'ambient_temp_f': s.results[ResultField.ambient],
      'concrete_temp_f': s.results[ResultField.concrete],
      'slump_in': s.results[ResultField.slump],
      'air_pct': s.results[ResultField.air],
      'unit_weight': {
        'measure_name': measure?.name ?? '',
        'measure_id': measure?.code ?? '',
        'tare_lb': s.tare,
        'gross_lb': s.gross,
        'vom_ft3': s.vom,
        'net_lb': s.netWeight == null ? '' : s.netWeight!.toStringAsFixed(2),
        'unit_weight_pcf': s.unitWeightText,
      },
    },
    'test_info': info,
    'test_info_labels': {for (final sec in infoSections) for (final f in sec.fields) f.key: f.label},
    'specimens': {
      'size': s.specimenSize,
      'count': specimenCount(s),
      'breaks': s.breaks,
      'saved_as': breaksLabel(s),
    },
    'ticket_read': s.ticketRead,
    'mix_materials': s.mixMaterials,
    'photos': photoPaths,
    'day_notes': day.notes,
    'pickup_confirmed_at': s.pickupConfirmedAt?.toIso8601String(),
    'pickup_line': s.pickupConfirmedAt == null ? null : pickupLine(s.pickupConfirmedAt!),
    'report_text': sampleReportText(project: project, day: day, s: s, measure: measure),
  };
}

/// Vital info only, for Review.
Map<String, dynamic> sampleReviewDetails({
  required FieldProject project,
  required FieldDay day,
  required FieldSample s,
  UwMeasure? measure,
  Map<String, String> photoPaths = const {},
}) {
  final info = testInfoValues(s, day, measureCode: measure?.code ?? '');
  info['field_sample_id'] = sendFieldSampleId(day, s, measureCode: measure?.code ?? '');
  return {
    'schema': 'merk_crete_pro_concrete_sample_review_v1',
    'project': {'name': project.name, 'number': project.number},
    'work_order_number': sendWo(day, s),
    'work_date': isoDay(day.date),
    'sample': s.name,
    'field_sample_id': info['field_sample_id'],
    'truck': s.truck,
    'load': s.load,
    'placement': s.placement,
    // Vital only: the mix as printed (Mix ID · official name), never the
    // inspector's nickname. No photo paths.
    'mix': [s.mix['mix_id'] ?? '', if ((s.mix['official_name'] ?? '').trim().toLowerCase() != (s.mix['mix_id'] ?? '').trim().toLowerCase()) s.mix['official_name'] ?? ''].where((x) => x.trim().isNotEmpty).join(' · '),
    'times': {for (final t in TruckTime.values) t.label: (t == TruckTime.cast ? effectiveCastAt(s) : s.times[t]) == null ? '' : hm((t == TruckTime.cast ? effectiveCastAt(s) : s.times[t])!)},
    'ambient_temp_f': s.results[ResultField.ambient],
    'concrete_temp_f': s.results[ResultField.concrete],
    'slump_in': s.results[ResultField.slump],
    'air_pct': s.results[ResultField.air],
    'unit_weight_pcf': s.unitWeightText,
    'specimens': '${specimenCount(s)} × ${breaksLabel(s)}',
    'yield_yd3': info['yield_yd3'],
    'relative_yield': info['relative_yield'],
    'pickup': s.pickupConfirmedAt == null ? null : pickupLine(s.pickupConfirmedAt!),
    'plant_name': effectiveInfo(s, 'plant', day: day),
    'plant_location': plantLocation(s),
  };
}

/// Where the plant is, exactly as the ticket (or the mix) printed it. Blank
/// when neither says: never guessed.
String plantLocation(FieldSample s) {
  String pick(Object? src, List<String> keys) {
    if (src is! Map) return '';
    for (final k in keys) {
      final v = '${src[k] ?? ''}'.trim();
      if (v.isNotEmpty && v.toLowerCase() != 'null') return v;
    }
    return '';
  }

  const keys = ['plant_location', 'plant_address', 'batch_plant_location', 'batch_plant_address', 'plant_city'];
  final t = pick(s.ticketRead['fields'], keys);
  return t.isNotEmpty ? t : pick(s.mix, keys);
}
