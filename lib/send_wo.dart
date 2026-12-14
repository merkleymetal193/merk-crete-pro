import 'models.dart';
import 'pickup/hooks.dart';
import 'test_info.dart';

/// 1.0.0+15 (send path only): the valid WO typed on this day's live pickups,
/// when they all agree. Empty when none has one or when they conflict.
String dayPickupWo(FieldDay d) {
  final wos = <String>{};
  for (final p in pickupHooks.store?.pickups ?? const []) {
    if (p.dayId == d.id && !p.isDeleted && isValidWo(p.workOrder)) wos.add(normalizeWo(p.workOrder));
  }
  return wos.length == 1 ? wos.first : '';
}

/// The pickup WO a sample's sent fields use, only when the sample and the day
/// have NO WO text at all (anything typed is never overridden). Else ''.
String _pickupFallbackWo(FieldDay d, FieldSample s) =>
    s.woNumber.trim().isEmpty && d.woNumber.trim().isEmpty ? dayPickupWo(d) : '';

/// work_order_number as sent: the same as sampleWo(), else the day's pickup WO.
String sendWo(FieldDay d, FieldSample s) {
  final w = sampleWo(d, s);
  return w.isNotEmpty ? w : _pickupFallbackWo(d, s);
}

/// Field sample ID as sent: the same as effectiveInfo(), else WO-Cnn from the
/// pickup WO. A typed Field sample ID is never replaced.
String sendFieldSampleId(FieldDay d, FieldSample s, {String measureCode = ''}) {
  final id = effectiveInfo(s, 'field_sample_id', day: d, measureCode: measureCode);
  if (id.isNotEmpty) return id;
  final wo = _pickupFallbackWo(d, s);
  return wo.isEmpty ? '' : '$wo-C${s.number.toString().padLeft(2, '0')}';
}
