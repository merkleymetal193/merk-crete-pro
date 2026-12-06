import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models.dart';
import '../theme.dart';

/// A work order from Master, as the inspector sees it (hub RLS already limits
/// the list to work orders assigned to or created by this inspector).
class MasterWorkOrder {
  const MasterWorkOrder({
    required this.id,
    required this.number,
    required this.projectId,
    required this.projectNumber,
    required this.projectName,
    this.workDate,
    this.contractor = '',
  });

  final String id;
  final String number;
  final String projectId;
  final String projectNumber;
  final String projectName;
  final DateTime? workDate;
  /// Work order client, used as the contractor.
  final String contractor;

  factory MasterWorkOrder.fromRow(Map<String, dynamic> m) {
    final p = m['projects'] is Map
        ? Map<String, dynamic>.from(m['projects'] as Map)
        : const <String, dynamic>{};
    return MasterWorkOrder(
      id: m['id'] as String,
      number: (m['wo_number'] as String?) ?? '',
      projectId: m['project_id'] as String,
      projectNumber: (p['project_code'] as String?) ??
          (m['project_code'] as String?) ??
          '',
      projectName: (p['name'] as String?) ?? (m['project_name'] as String?) ?? '',
      workDate: m['work_date'] == null ? null : DateTime.tryParse('${m['work_date']}'),
      contractor: (m['client'] as String?) ?? '',
    );
  }
}

class WorkOrderSource {
  WorkOrderSource({this.client});
  final SupabaseClient? client;
  SupabaseClient get _c => client ?? Supabase.instance.client;

  bool get signedIn {
    try {
      return _c.auth.currentUser != null;
    } catch (_) {
      return false;
    }
  }

  /// Newest first.
  Future<List<MasterWorkOrder>> list() async {
    final rows = await _c
        .from('work_orders')
        .select(
          'id, wo_number, project_id, project_code, project_name, client, work_date, projects(project_code, name)',
        )
        .order('work_date', ascending: false, nullsFirst: false)
        .limit(200);
    final out = [
      for (final r in rows as List)
        MasterWorkOrder.fromRow(Map<String, dynamic>.from(r as Map)),
    ];
    return out;
  }
}

String _iso(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Same picker the other MERK apps use. Returns null if the sheet is dismissed.
Future<MasterWorkOrder?> pickMasterWorkOrder(BuildContext context) {
  final source = WorkOrderSource();
  if (!source.signedIn) {
    return Future.value(null);
  }
  final future = source.list();
  return showModalBottomSheet<MasterWorkOrder>(
    context: context,
    backgroundColor: Colors.white,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
        child: FutureBuilder<List<MasterWorkOrder>>(
          future: future,
          builder: (ctx, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator(color: MerkColors.accent)),
              );
            }
            final list = snap.data ?? const <MasterWorkOrder>[];
            if (snap.hasError || list.isEmpty) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  snap.hasError
                      ? "Couldn't reach Master. Try again in a moment."
                      : 'No work orders in Master yet.',
                  style: const TextStyle(color: MerkColors.muted),
                ),
              );
            }
            return ListView(
              shrinkWrap: true,
              children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Pick a work order',
                    style: TextStyle(color: MerkColors.accent, fontWeight: FontWeight.w600),
                  ),
                ),
                for (final w in list)
                  ListTile(
                    title: Text(woHeadline(woShown(w.number)), style: const TextStyle(color: MerkColors.ink)),
                    subtitle: Text(
                      [
                        'Project ${w.projectNumber}',
                        if (w.projectName.isNotEmpty) w.projectName,
                        if (w.workDate != null) _iso(w.workDate!),
                      ].join(' · '),
                      style: const TextStyle(color: MerkColors.muted, fontSize: 12),
                    ),
                    onTap: () => Navigator.pop(ctx, w),
                  ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
