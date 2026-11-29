import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/ticket_reader.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/test_info.dart';

/// Real hub read-ticket v8 answers (concrete kinds) saved as fixtures.
Map<String, dynamic> fx(String n) => jsonDecode(File('test/fixtures/$n.json').readAsStringSync()) as Map<String, dynamic>;

void main() {
  test('concrete_mix_design read fills every Master Mix field it printed', () {
    final m = mixFieldsFromRead(fx('concrete_mix_design'));
    expect(m['official_name'], '4000 PSI 3/4" Pump Mix w/ WR');
    expect(m['mix_id'], '4SP3410A');
    expect(m['supplier'], 'Coastal Ready Mix');
    expect(m['batch_plant'], 'Plant 12');
    expect(m['design_strength_psi'], '4000');
    expect(m['required_strength_psi'], '5200');
    expect(m['acceptance_age_days'], '28');
    expect(m['unit_weight_pcf'], '145');
    expect(m['slump_min_in'], '3');
    expect(m['slump_max_in'], '5');
    expect(m['wc_ratio'], '0.45');
    expect(m['cement_factor'], '6');
    expect(m['revision'], 'Rev 2');
    expect(m['source_date'], '2026-10-14');
    expect(m['approval_ref'], 'Approved submittal 03 30 00-014');
    expect(m.containsKey('air_min_pct'), isFalse, reason: 'air not specified: stays blank');
    expect(m['materials_text'], isNotEmpty);
  });

  test('concrete_ticket read fills sample and Test Info', () {
    final day = FieldDay(id: 'd', date: DateTime(2026, 11, 28), woNumber: 'W01-26-31540');
    final s = FieldSample(id: 's', number: 1);
    final n = applyTicketToSample(s, fx('concrete_ticket'), dayDate: day.date);
    expect(n, greaterThan(3));
    expect(s.truck, '31');
    expect(s.load, '6');
    expect(s.batchedAt, DateTime(2026, 11, 28, 7, 24));
    String i(String k) => effectiveInfo(s, k, day: day);
    expect(i('ticket'), '884512');
    expect(i('batch_size_yd3'), '10');
    expect(i('cumulative_yd3'), '60');
    expect(i('supplier'), 'Coastal Ready Mix');
    expect(i('design_strength_psi'), '4000');
    expect(i('contractor'), 'Alder Construction');
    expect(i('mix'), '4SP3410A · 4000 PSI 3/4" Pump Mix w/ WR');
    expect(i('time_batched'), isNotEmpty);
  });
}
