
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/ticket_reader.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/test_info.dart';

Map<String, dynamic> fx(String n) => jsonDecode(File('test/fixtures/$n.json').readAsStringSync()) as Map<String, dynamic>;

/// Copy a real ticket and optionally add fields (e.g. moisture water the
/// current read-ticket response does not yet return).
Map<String, dynamic> withFields(Map<String, dynamic> ticket, Map<String, dynamic> extra) {
  final out = Map<String, dynamic>.from(ticket);
  final fields = Map<String, dynamic>.from(ticket['fields'] as Map);
  fields.addAll(extra);
  out['fields'] = fields;
  if (ticket['materials'] is List) out['materials'] = List.from(ticket['materials'] as List);
  return out;
}

String wc(FieldSample s, FieldDay d) => effectiveInfo(s, 'wc_ratio', day: d);

void main() {
  final day = FieldDay(id: 'd', date: DateTime(2026, 11, 25));

  FieldSample applied(Map<String, dynamic> t, {DateTime? date}) {
    final s = FieldSample(id: 'x', number: 1);
    applyTicketToSample(s, t, dayDate: date ?? day.date);
    return s;
  }

  group('National ticket 274634 w/cm', () {
    // Cement 5390 + fly ash 1790 = 7180 lb. 8.33 lb/gal.
    test('fixture b (batched 218.5 gal, no moisture): 218.5 × 8.33 / 7180', () {
      final t = fx('real/national_273983_b');
      expect(ticketCementitiousLb(t), 7180);
      expect(ticketMixWaterLb(t), closeTo(218.5 * 8.33, 0.001));
      expect(ticketWcRatio(t), closeTo(218.5 * 8.33 / 7180, 0.000001));
      final s = applied(t);
      expect(wc(s, day), (218.5 * 8.33 / 7180).toStringAsFixed(3)); // 0.253
    });

    test('fixture a (batched 219 gal, no moisture): 219 × 8.33 / 7180', () {
      final t = fx('real/national_273983_a');
      expect(ticketWcRatio(t), closeTo(219 * 8.33 / 7180, 0.000001));
      expect(wc(applied(t), day), (219 * 8.33 / 7180).toStringAsFixed(3)); // 0.254
    });

    test('missing moisture is skipped, not invented (current hub response)', () {
      final t = fx('real/national_273983_b');
      expect((t['fields'] as Map)['water_moisture_gal'], isNull);
      expect((t['fields'] as Map)['moisture_water_gal'], isNull);
      expect(ticketWcRatio(t), closeTo(218.5 * 8.33 / 7180, 0.000001));
    });

    test('when moisture water is present: (218.5 + 58.8) × 8.33 / 7180', () {
      final t = withFields(fx('real/national_273983_b'), {'water_moisture_gal': 58.8});
      expect(ticketMixWaterLb(t), closeTo((218.5 + 58.8) * 8.33, 0.001));
      expect(ticketWcRatio(t), closeTo((218.5 + 58.8) * 8.33 / 7180, 0.000001));
      expect(wc(applied(t), day), ((218.5 + 58.8) * 8.33 / 7180).toStringAsFixed(3)); // 0.322
    });

    test('moisture_water_gal alias is accepted', () {
      final t = withFields(fx('real/national_273983_b'), {'moisture_water_gal': 58.8});
      expect(ticketWcRatio(t), closeTo((218.5 + 58.8) * 8.33 / 7180, 0.000001));
    });

    test('site water added before the test counts', () {
      final t = fx('real/national_273983_b');
      final s = applied(t);
      expect(wc(s, day), (218.5 * 8.33 / 7180).toStringAsFixed(3));
      s.info['water_before_gal'] = '10';
      expect(wc(s, day), ((218.5 + 10) * 8.33 / 7180).toStringAsFixed(3)); // 0.265
    });

    test('site water before and after the test both count', () {
      final t = withFields(fx('real/national_273983_b'), {'water_moisture_gal': 58.8});
      final s = applied(t);
      s.info['water_before_gal'] = '10';
      s.info['water_after_gal'] = '5';
      expect(wc(s, day), ((218.5 + 58.8 + 10 + 5) * 8.33 / 7180).toStringAsFixed(3)); // 0.339
    });

    test('a typed wc_ratio wins over the calculated value', () {
      final s = applied(fx('real/national_273983_b'));
      setInfo(s, 'wc_ratio', '0.40');
      expect(wc(s, day), '0.40');
    });

    test('no cementitious weights: wc_ratio stays blank (never guessed)', () {
      final t = {
        'kind': 'concrete_ticket',
        'fields': {'water_batched_gal': 218.5, 'ticket_number': '1'},
        'materials': [],
      };
      expect(ticketWcRatio(t), isNull);
      expect(wc(applied(t), day), '');
    });

    test('no batched water: wc_ratio stays blank (never guessed)', () {
      expect(ticketWcRatio(fx('concrete_ticket')), isNull);
      expect(wc(applied(fx('concrete_ticket'), date: DateTime(2026, 11, 28)), FieldDay(id: 'd', date: DateTime(2026, 11, 28))), '');
    });
  });

  group('other tickets and mix fallback', () {
    test('Catalina 2168286: 218 gal × 8.33 / (4470 + 1530)', () {
      final t = fx('real/catalina_2168286');
      expect(ticketCementitiousLb(t), 6000);
      expect(ticketWcRatio(t), closeTo(218 * 8.33 / 6000, 0.000001));
      expect(wc(applied(t, date: DateTime(2026, 11, 21)), FieldDay(id: 'd', date: DateTime(2026, 11, 21))), (218 * 8.33 / 6000).toStringAsFixed(3)); // 0.303
    });

    test('printed water_batched_lb is used (concrete_ticket_total)', () {
      final t = fx('concrete_ticket_total');
      // Cement 4710 + fly ash 935 = 5645; water 2370 lb
      expect(ticketCementitiousLb(t), 5645);
      expect(ticketWcRatio(t), closeTo(2370 / 5645, 0.000001));
    });

    test('without a ticket, the mix design wc_ratio is shown', () {
      final s = FieldSample(id: 'x', number: 1);
      s.mix['wc_ratio'] = '0.45';
      expect(wc(s, day), '0.45');
    });
  });

  group('existing-field auto-fill from the ticket', () {
    test('time_arrived fills the sample arrived time when it is blank', () {
      final s = applied(fx('real/national_273983_b'));
      expect(s.times[TruckTime.arrived], DateTime(2026, 11, 25, 10, 0));
      expect(s.batchedAt, DateTime(2026, 11, 25, 9, 21));
      expect(s.truck, '20054');
      expect(s.load, '1');
      expect(effectiveInfo(s, 'ticket', day: day), '274634');
      expect(effectiveInfo(s, 'plant', day: day), '142');
      expect(effectiveInfo(s, 'supplier', day: day), 'NATIONAL READY MIXED CONCRETE CO.');
      expect(effectiveInfo(s, 'batch_size_yd3', day: day), '9');
      expect(effectiveInfo(s, 'cumulative_yd3', day: day), '9');
    });

    test('time_arrived from concrete_ticket fixture (7:42 AM) fills arrived', () {
      final s = applied(fx('concrete_ticket'), date: DateTime(2026, 11, 28));
      expect(s.times[TruckTime.arrived], DateTime(2026, 11, 28, 7, 42));
      expect(s.batchedAt, DateTime(2026, 11, 28, 7, 24));
    });

    test('an already-stamped arrived time is not overwritten', () {
      final s = FieldSample(id: 'x', number: 1);
      s.times[TruckTime.arrived] = DateTime(2026, 11, 25, 11, 15);
      applyTicketToSample(s, fx('real/national_273983_b'), dayDate: day.date);
      expect(s.times[TruckTime.arrived], DateTime(2026, 11, 25, 11, 15));
    });

    test('Leave Plant as time_loaded does not replace time_batched', () {
      final t = withFields(fx('real/national_273983_b'), {'time_loaded': '9:30'});
      final s = applied(t);
      expect(s.batchedAt, DateTime(2026, 11, 25, 9, 21));
      expect(s.times[TruckTime.arrived], DateTime(2026, 11, 25, 10, 0));
    });

    test('time_loaded fills batchedAt when time_batched is blank', () {
      final t = withFields(fx('real/national_273983_b'), {'time_batched': null, 'time_loaded': '9:30'});
      expect(applied(t).batchedAt, DateTime(2026, 11, 25, 9, 30));
    });

    test('plant number + plant_name fill the existing Plant field', () {
      final t = withFields(fx('real/national_273983_b'), {'plant_name': 'Canoga Park'});
      final s = applied(t);
      expect(effectiveInfo(s, 'plant', day: day), '142 Canoga Park');
    });

    test('a plant value that already includes the name is not duplicated', () {
      final t = withFields(fx('real/national_273983_b'), {'plant': '142 Canoga Park', 'plant_name': 'Canoga Park'});
      expect(effectiveInfo(applied(t), 'plant', day: day), '142 Canoga Park');
    });

    test('batch_plant still wins (Catalina Alameda Plant)', () {
      final s = applied(fx('real/catalina_2168286'), date: DateTime(2026, 11, 21));
      expect(effectiveInfo(s, 'plant', day: FieldDay(id: 'd', date: DateTime(2026, 11, 21))), 'Alameda Plant');
    });
  });
}
