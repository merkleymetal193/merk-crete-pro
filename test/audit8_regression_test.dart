// Regression tests from Baily's zip 7 audit probes (P1–P11).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/pickup/pickup_map_osm.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/voice/voice_parse.dart';

List<String> sums(String w) => parseVoiceCommands(w).map((c) => c.summary).toList();

void main() {
  group('voice lookback', () {
    test('P1 "slump four air" must not reuse slump\'s 4 for air', () {
      expect(sums('slump four air'), ['Slump 4']);
    });
    test('P2 "air 5.2 temp" (temp value cut off) must not set concrete temp 5.2', () {
      expect(sums('air 5.2 temp'), ['Air 5.2']);
    });
    test('P3 "temp 68 ambient" must not set ambient 68', () {
      expect(sums('temp 68 ambient'), ['Concrete temp 68']);
    });
    test('P4 "we are at 5 slump" - "are" must not be treated as air', () {
      expect(sums('we are at 5 slump').where((s) => s.startsWith('Air')), isEmpty);
    });
    test('P5 "the temps are 68 and 72" - "are" homophone false positive', () {
      expect(sums('the temps are 68 and 72'), isNot(contains('Air 68')));
    });
    test('P6 "72 amb 68 temp" must not write 68 to both ambient and concrete', () {
      expect(sums('72 amb 68 temp'), isNot(containsAll(['Ambient temp 68', 'Concrete temp 68'])));
    });
    test('P7 "air five point two percent temp sixty eight" still fills both', () {
      expect(sums('air five point two percent temp sixty eight'), ['Air 5.2', 'Concrete temp 68']);
    });
  });

  group('w/cm units', () {
    test('P8 water material with no unit (gal value) must not be assumed lb', () {
      final t = <String, dynamic>{
        'fields': <String, dynamic>{},
        'materials': [
          {'id': 'cement', 'name': 'Cement', 'actual_lb': 5390},
          {'id': 'fly_ash', 'name': 'Fly Ash', 'actual_lb': 1790},
          {'id': 'water', 'name': 'Water', 'actual_lb': 218.5, 'unit': null},
        ],
      };
      // ticketBatchWeightLb refuses to guess the unit; w/cm should too.
      expect(ticketBatchWeightLb(t), isNull);
      expect(ticketWcRatio(t), isNull, reason: 'got ${ticketWcRatio(t)} (218.5/7180 treated as lb)');
    });
    test('P9 a "Total cementitious" line must not double-count', () {
      final t = <String, dynamic>{
        'fields': <String, dynamic>{'water_batched_gal': 218.5},
        'materials': [
          {'id': 'cement', 'name': 'Cement', 'actual_lb': 5390, 'unit': 'lb'},
          {'id': 'fly_ash', 'name': 'Fly Ash', 'actual_lb': 1790, 'unit': 'lb'},
          {'id': null, 'name': 'Total Cementitious', 'actual_lb': 7180, 'unit': 'lb'},
        ],
      };
      expect(ticketCementitiousLb(t), 7180);
    });
  });

  group('pickup map pin drag', () {
    testWidgets('P10 dragging the pin saves a new point without throwing', (tester) async {
      double? gotLat;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 280,
            child: OsmPickupMap(lat: 40.0, lon: -111.0, onPinMoved: (la, lo) => gotLat = la),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      final pin = find.byWidgetPredicate((w) => w is CustomPaint && w.size == const Size(48, 64));
      expect(pin, findsOneWidget);
      await tester.drag(pin, const Offset(60, 0));
      await tester.pump();
      final err = tester.takeException();
      expect(err, isNull, reason: 'exception: $err');
      expect(gotLat, isNotNull, reason: 'onPinMoved never called');
    });
    testWidgets('P11 long-press saves a point', (tester) async {
      double? gotLat;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 280,
            child: OsmPickupMap(lat: 40.0, lon: -111.0, onPinMoved: (la, lo) => gotLat = la),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.longPressAt(const Offset(100, 100));
      await tester.pump();
      tester.takeException();
      expect(gotLat, isNotNull);
    });
  });
}
