
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/voice/voice_parse.dart';

void main() {
  List<String> sums(String w) => parseVoiceCommands(w).map((c) => c.summary).toList();

  group('air is enough, with or without percent', () {
    for (final w in [
      'air 5.2',
      'air 5',
      'air 5 percent',
      'air 5 %',
      'air five point two',
      'air five point two percent',
      'air five',
      'Air 5.2',
      'AIR FIVE POINT TWO',
    ]) {
      test('"$w"', () {
        final c = parseVoiceCommands(w);
        expect(c, isNotEmpty, reason: w);
        expect(c.single.target, VoiceTarget.air, reason: w);
        expect(c.single.value, anyOf('5.2', '5'), reason: w);
      });
    }

    test('number before "air" (speech often comes out this way)', () {
      expect(sums('5.2 air'), ['Air 5.2']);
      expect(sums('5 percent air'), ['Air 5']);
      expect(sums('five point two air'), ['Air 5.2']);
    });

    test('speech-to-text homophones of air still fill Air %', () {
      for (final w in ['heir 5.2', 'err 5.2', 'hair 5.2', 'aire 5.2']) {
        expect(sums(w), ['Air 5.2'], reason: w);
      }
    });
  });

  group('amb is ambient temp; bare temp is concrete', () {
    test('amb 72', () => expect(sums('amb 72'), ['Ambient temp 72']));
    test('amb temp 72', () => expect(sums('amb temp 72'), ['Ambient temp 72']));
    test('amb temperature 72', () => expect(sums('amb temperature 72'), ['Ambient temp 72']));
    test('ambient 72', () => expect(sums('ambient 72'), ['Ambient temp 72']));
    test('ambient temp 72', () => expect(sums('ambient temp 72'), ['Ambient temp 72']));
    test('temp 68', () => expect(sums('temp 68'), ['Concrete temp 68']));
    test('temperature 68', () => expect(sums('temperature 68'), ['Concrete temp 68']));
    test('concrete temp 68', () => expect(sums('concrete temp 68'), ['Concrete temp 68']));
    test('"air temp" stays ambient (longer name wins over air)', () {
      expect(sums('air temp 58'), ['Ambient temp 58']);
    });
  });

  group('combined phrases', () {
    test('slump 4.5 air 5.2 temp 68 amb 74', () {
      expect(sums('slump 4.5 air 5.2 temp 68 amb 74'), [
        'Slump 4.5',
        'Air 5.2',
        'Concrete temp 68',
        'Ambient temp 74',
      ]);
    });
    test('air five point two temp 68 amb 72', () {
      expect(sums('air five point two temp 68 amb 72'), [
        'Air 5.2',
        'Concrete temp 68',
        'Ambient temp 72',
      ]);
    });
    test('existing: temp, slump, air together', () {
      expect(sums('temp sixty six degrees slump four point five air two point o'), [
        'Concrete temp 66',
        'Slump 4.5',
        'Air 2.0',
      ]);
    });
    test('existing: air temp is ambient; delete air temp', () {
      expect(sums('unit weight 44 point 4 air temp 58'), ['Gross wt 44.4', 'Ambient temp 58']);
      expect(parseVoiceCommands('delete air temp').single.delete, isTrue);
      expect(parseVoiceCommands('delete air temp').single.target, VoiceTarget.ambient);
    });
  });
}
