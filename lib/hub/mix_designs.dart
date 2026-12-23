// ADD (1.0.0+20, Hub mix_designs zero-click): shared mix designs on the Hub
// (public.mix_designs, migration 19). @batch writes emailed mix sheets there
// (source 'dispatch_bot'); Batch Plant and Crete Pro read them and can write
// back. This file maps Hub rows to Crete Pro SavedMix entries, merges them
// without clobbering what the inspector typed, picks the day's linked mix for
// zero-click auto-populate, and builds the row Crete Pro pushes back.

import '../models.dart';

/// Read/write access to public.mix_designs. Kept apart from [HubGateway] so
/// the existing gateway contract (and every test fake of it) is unchanged; a
/// hub that does not implement this is simply never synced with.
abstract class HubMixDesigns {
  /// Every mix_designs row on any of [projectIds].
  Future<List<Map<String, dynamic>>> readMixDesigns(List<String> projectIds);

  /// The project a hub work order belongs to (for a day linked to a work
  /// order whose project id the phone does not know yet), or null.
  Future<String?> projectOfWorkOrder(String workOrderId);

  /// Upserts one Crete Pro mix onto [projectId] (one row per project + mix ID,
  /// case-insensitive). Only non-blank values are sent, so a blank on the
  /// phone never clears a value the Hub already has. Returns the row id.
  Future<String?> pushMixDesign(String projectId, Map<String, dynamic> row, {List<String> workOrderIds = const []});
}

String _t(Object? v) {
  if (v == null) return '';
  if (v is num) return v.toString();
  if (v is bool || v is Map || v is List) return '';
  final s = '$v'.trim();
  return s.toLowerCase() == 'null' ? '' : s;
}

double? _n(Object? v) {
  final s = _t(v);
  return s.isEmpty ? null : double.tryParse(s.replaceAll(',', ''));
}

/// A derived number written like the rest of Crete's mix fields.
String _fmt(double v) {
  var s = v.toStringAsFixed(2);
  if (s.contains('.')) s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return s;
}

String mixKey(String mixId) => mixId.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');

/// Hub columns that map one-to-one onto SavedMix field keys.
const hubMixColumns = <String>[
  'official_name',
  'mix_id',
  'supplier',
  'batch_plant',
  'plant_location',
  'design_strength_psi',
  'required_strength_psi',
  'acceptance_age_days',
  'unit_weight_pcf',
  'slump_target_in',
  'slump_tolerance_in',
  'slump_min_in',
  'slump_max_in',
  'air_target_pct',
  'air_min_pct',
  'air_max_pct',
  'wc_ratio',
  'cement_factor',
  'water_design_gal',
  'cementitious_lb_per_yd3',
  'source_date',
  'revision',
  'approval_ref',
];

/// Reader names that may appear instead (a row written with reader keys).
const _aliases = <String, List<String>>{
  'mix_id': ['mix_design_number'],
  'official_name': ['official_mix_name'],
  'supplier': ['producer', 'ready_mix_supplier'],
  'cement_factor': ['cement_factor_sacks'],
  'air_min_pct': ['air_min_percent'],
  'air_max_pct': ['air_max_percent'],
};

/// SavedMix fields from one public.mix_designs row.
/// - slump min/max: as stored, else target -/+ tolerance when both are known.
///   A bare target with no tolerance is kept as slump_target_in only (a
///   range is never invented).
/// - air min/max: as stored; a bare target is kept as air_target_pct only.
Map<String, String> mixFieldsFromHubRow(Map<String, dynamic> row) {
  final out = <String, String>{};
  for (final c in hubMixColumns) {
    var v = _t(row[c]);
    if (v.isEmpty) {
      for (final a in _aliases[c] ?? const <String>[]) {
        v = _t(row[a]);
        if (v.isNotEmpty) break;
      }
    }
    if (v.isNotEmpty) out[c] = v;
  }
  // Postgres numeric text can carry ".0" on whole numbers ("5000.0").
  for (final k in const ['design_strength_psi', 'required_strength_psi', 'acceptance_age_days']) {
    final v = out[k];
    if (v != null) {
      final n = double.tryParse(v);
      if (n != null && n == n.roundToDouble()) out[k] = n.toInt().toString();
    }
  }
  if ((out['slump_min_in'] ?? '').isEmpty || (out['slump_max_in'] ?? '').isEmpty) {
    final t = _n(row['slump_target_in']);
    final tol = _n(row['slump_tolerance_in']);
    if (t != null && tol != null && tol > 0) {
      if ((out['slump_min_in'] ?? '').isEmpty) out['slump_min_in'] = _fmt(t - tol);
      if ((out['slump_max_in'] ?? '').isEmpty) out['slump_max_in'] = _fmt(t + tol);
    }
  }
  final mt = hubMaterialsText(row);
  if (mt.isNotEmpty) out['materials_text'] = mt;
  return out;
}

/// "CEM1L 600 lb · Fly Ash F 200 lb · EU WR-91 24 oz", same style as the
/// mix reader (ticket_reader.materialsText).
String hubMaterialsText(Map<String, dynamic> row) {
  final parts = <String>[];
  final mats = row['materials'];
  if (mats is List) {
    for (final m in mats) {
      if (m is! Map) continue;
      final name = _t(m['name']);
      final w = _t(m['design_per_yard_lb'] ?? m['target_lb']);
      if (name.isEmpty) continue;
      parts.add(w.isEmpty ? name : '$name $w lb');
    }
  }
  final ads = row['admixtures'];
  if (ads is List) {
    for (final a in ads) {
      if (a is! Map) continue;
      final name = _t(a['name']);
      final v = _t(a['design_per_yard']);
      final u = _t(a['unit']);
      if (name.isEmpty) continue;
      parts.add(v.isEmpty ? name : '$name $v${u.isEmpty ? '' : ' $u'}');
    }
  }
  return parts.join(' · ');
}

List<String> hubRowWorkOrders(Map<String, dynamic> row) {
  final out = <String>[];
  final one = _t(row['work_order_id']);
  if (one.isNotEmpty) out.add(one);
  final many = row['work_order_ids'];
  if (many is List) {
    for (final w in many) {
      final s = _t(w);
      if (s.isNotEmpty && !out.contains(s)) out.add(s);
    }
  }
  return out;
}

/// What the phone remembers about a saved mix that came from (or went to)
/// the Hub. Kept in the store, not on the mix, so nothing new is sent in a
/// sample's mix record.
class HubMixLink {
  HubMixLink({this.hubId = '', this.projectId = '', List<String>? workOrderIds, Map<String, String>? hubFields, this.hubNickname = ''})
      : workOrderIds = workOrderIds ?? [],
        hubFields = hubFields ?? {};
  String hubId;
  String projectId;
  List<String> workOrderIds;

  /// The Hub's values as last pulled, so a later Hub change updates a field
  /// the inspector has not edited since, while his own edit always stays.
  Map<String, String> hubFields;
  String hubNickname;

  Map<String, dynamic> toJson() => {
        'hubId': hubId,
        'projectId': projectId,
        'workOrderIds': workOrderIds,
        'hubFields': hubFields,
        'hubNickname': hubNickname,
      };

  factory HubMixLink.fromJson(Map<String, dynamic> j) => HubMixLink(
        hubId: _t(j['hubId']),
        projectId: _t(j['projectId']),
        workOrderIds: [for (final w in (j['workOrderIds'] as List? ?? const [])) '$w'],
        hubFields: {for (final e in (j['hubFields'] is Map ? j['hubFields'] as Map : const {}).entries) '${e.key}': '${e.value}'},
        hubNickname: _t(j['hubNickname']),
      );
}

/// Merges Hub rows into [mixes]. Returns true when anything changed.
/// - Same mix ID (case/spaces ignored) = same mix: blanks are filled, a
///   field still equal to what the Hub gave last time follows the Hub, and
///   anything the inspector typed or edited stays.
/// - The nickname is only ever taken from the Hub when the local one is blank.
/// - Materials: taken when the local list is empty.
bool mergeHubMixRows(List<SavedMix> mixes, Map<String, HubMixLink> links, List<Map<String, dynamic>> rows) {
  var changed = false;
  for (final row in rows) {
    final hub = mixFieldsFromHubRow(row);
    final id = hub['mix_id'] ?? '';
    if (id.isEmpty) continue;
    final key = mixKey(id);
    SavedMix? m;
    for (final x in mixes) {
      if (mixKey(x.mixId) == key) {
        m = x;
        break;
      }
    }
    if (m == null) {
      m = SavedMix(id: newFieldId(), fields: Map.of(hub));
      final mats = row['materials'];
      if (mats is List) m.materials = List<dynamic>.from(mats);
      m.sourceFile = _t(row['source_file_name']);
      mixes.add(m);
      changed = true;
    }
    final link = links.putIfAbsent(m.id, () => HubMixLink());
    final hubNick = _t(row['nickname']);
    for (final e in hub.entries) {
      final local = (m.fields[e.key] ?? '').trim();
      final base = link.hubFields[e.key];
      if (local.isEmpty) {
        m.fields[e.key] = e.value;
        changed = true;
      } else if (base != null && local == base.trim() && local != e.value) {
        m.fields[e.key] = e.value;
        changed = true;
      }
    }
    if (hubNick.isNotEmpty) {
      final local = m.nickname.trim();
      if (local.isEmpty || (local == link.hubNickname && local != hubNick)) {
        m.nickname = hubNick;
        changed = true;
      }
    }
    if (m.materials.isEmpty && row['materials'] is List && (row['materials'] as List).isNotEmpty) {
      m.materials = List<dynamic>.from(row['materials'] as List);
      changed = true;
    }
    final hid = _t(row['id']);
    final pid = _t(row['project_id']);
    if (hid.isNotEmpty && link.hubId != hid) {
      link.hubId = hid;
      changed = true;
    }
    if (pid.isNotEmpty && link.projectId != pid) {
      link.projectId = pid;
      changed = true;
    }
    for (final w in hubRowWorkOrders(row)) {
      if (!link.workOrderIds.contains(w)) {
        link.workOrderIds.add(w);
        changed = true;
      }
    }
    if (hubNick != link.hubNickname) link.hubNickname = hubNick;
    for (final e in hub.entries) {
      link.hubFields[e.key] = e.value;
    }
  }
  return changed;
}

/// The one saved mix tied on the Hub to work order [workOrderId], or null
/// when none or more than one is tied to it (two mixes on one work order,
/// e.g. SR 57/60 RRM23043 and RRM20034: the ticket's Mix ID decides).
SavedMix? linkedMixForWorkOrder(List<SavedMix> mixes, Map<String, HubMixLink> links, String? workOrderId) {
  final wo = (workOrderId ?? '').trim();
  if (wo.isEmpty) return null;
  SavedMix? hit;
  for (final m in mixes) {
    final l = links[m.id];
    if (l == null || !l.workOrderIds.contains(wo)) continue;
    if (hit != null) return null;
    hit = m;
  }
  return hit;
}

/// The row Crete Pro pushes for a saved mix (source 'crete_pro'). Blank
/// values are left out so they never clear the Hub.
Map<String, dynamic> hubRowFromSavedMix(SavedMix m) {
  const numeric = {
    'design_strength_psi', 'required_strength_psi', 'acceptance_age_days', 'unit_weight_pcf', 'slump_target_in', 'slump_tolerance_in',
    'slump_min_in', 'slump_max_in', 'air_target_pct', 'air_min_pct', 'air_max_pct', 'wc_ratio', 'cement_factor', 'water_design_gal',
    'cementitious_lb_per_yd3',
  };
  final row = <String, dynamic>{'mix_id': m.mixId, 'source': 'crete_pro'};
  if (m.nickname.trim().isNotEmpty) row['nickname'] = m.nickname.trim();
  for (final c in hubMixColumns) {
    if (c == 'mix_id') continue;
    final v = m.f(c);
    if (v.isEmpty) continue;
    if (numeric.contains(c)) {
      final n = double.tryParse(v.replaceAll(',', ''));
      if (n == null) continue;
      row[c] = c == 'acceptance_age_days' ? n.round() : n;
    } else {
      row[c] = v;
    }
  }
  if (m.materials.isNotEmpty) row['materials'] = m.materials;
  if (m.sourceFile.trim().isNotEmpty) row['source_file_name'] = m.sourceFile.trim();
  return row;
}
