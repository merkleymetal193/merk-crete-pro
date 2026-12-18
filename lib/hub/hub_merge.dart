// ADD (1.0.0+19, Crete <-> Master +20 Pocket Mode two-way sync):
// Master +20 Pocket Mode writes spoken sample readings into the same hub row
// Crete Pro writes (table tests, app 'field', record_type 'concrete_sample',
// keyed by details.test_key = the Crete sample id; plus its Review copy
// 'concrete_sample_review', test_key 'review-<id>'):
//   concrete_temp -> results.concrete_temp_f / test_info.concrete_temp_f
//   air_temp      -> results.ambient_temp_f  / test_info.air_temp_f
//   slump         -> results.slump_in        / test_info.measured_slump_in
//   air_percent   -> results.air_pct         / test_info.air_content_pct
//   unit_weight   -> results.unit_weight.unit_weight_pcf / test_info.unit_weight_pcf
//   notes         -> appended to test_info.sample_remarks
// This file reads those rows back and merges them into the local sample, so a
// Crete re-send never overwrites what Master wrote, while a newer edit typed
// in Crete Pro always wins.

/// Read-only hub access for the merge. Kept apart from [HubGateway] so the
/// existing gateway contract (and every test fake of it) is unchanged; a hub
/// that does not implement this is simply never merged from.
abstract class HubSampleReader {
  /// The hub concrete_sample rows whose details.test_key is in [testKeys].
  /// Each map: 'test_key', 'details', 'updated_at'.
  Future<List<Map<String, dynamic>>> readSampleRows(List<String> testKeys);
}

/// The six spoken fields, by merge name.
const hubMergeFields = ['concrete_temp', 'air_temp', 'slump', 'air_percent', 'unit_weight', 'remarks'];

String _t(Object? v) => v == null ? '' : '$v'.trim();

Map<String, dynamic> _m(Object? v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

/// The spoken fields as they sit on a hub concrete_sample row's [details].
/// results.* first (what Master writes), test_info.* as the fallback.
Map<String, String> hubSpokenFields(Map<String, dynamic> details) {
  final res = _m(details['results']);
  final info = _m(details['test_info']);
  final uw = _m(res['unit_weight']);
  String pick(Object? a, Object? b) => _t(a).isNotEmpty ? _t(a) : _t(b);
  return {
    'concrete_temp': pick(res['concrete_temp_f'], info['concrete_temp_f']),
    'air_temp': pick(res['ambient_temp_f'], info['air_temp_f']),
    'slump': pick(res['slump_in'], info['measured_slump_in']),
    'air_percent': pick(res['air_pct'], info['air_content_pct']),
    'unit_weight': pick(uw['unit_weight_pcf'], info['unit_weight_pcf']),
    'remarks': _t(info['sample_remarks']),
  };
}

/// Same text, ignoring number formatting ("72" vs "72.0") and spacing.
bool hubSameValue(String a, String b) {
  final x = a.trim(), y = b.trim();
  if (x == y) return true;
  final nx = double.tryParse(x), ny = double.tryParse(y);
  return nx != null && ny != null && nx == ny;
}

/// One field. [local] = Crete's value now, [hub] = the hub row's value,
/// [base] = the value both sides agreed on at the last sync (null = never
/// synced by +19). Returns the value Crete should hold.
/// - hub blank: keep local (a hub blank never clears Crete).
/// - same: keep local.
/// - local changed since the last sync (differs from base): Chris's newer
///   Crete edit wins.
/// - local unchanged since the last sync: the hub value is newer, take it.
/// - never synced: take the hub only into a blank local field.
String mergeHubField({required String local, required String hub, required String? base, bool unchangedSinceSend = false}) {
  final l = local.trim(), h = hub.trim();
  if (h.isEmpty) return local;
  if (hubSameValue(l, h)) return local;
  if (base == null && unchangedSinceSend) {
    // Sent by +18 (no +19 sync state yet) and not edited in Crete since:
    // a different hub value can only have come from Master afterwards.
    return h;
  }
  if (base != null) {
    if (!hubSameValue(l, base)) return local;
    return h;
  }
  return l.isEmpty ? h : local;
}
