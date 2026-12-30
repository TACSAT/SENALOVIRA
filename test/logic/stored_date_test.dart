// EN: The quick date reader must agree with the way dates were read before, for every
//     text: a different day here would change someone's count.
// FR: Le lecteur rapide de dates doit concorder avec l'ancienne lecture, pour tout texte :
//     un jour différent ici changerait le compte de quelqu'un.

import 'package:flutter_test/flutter_test.dart';
import 'package:snowbird_in_usa_tracker/models/stored_date.dart';

DateTime? _before(String text) {
  final d = DateTime.tryParse(text);
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

void main() {
  test('every day of 80 years reads the same as before', () {
    for (var i = 0; i < 80 * 366; i++) {
      final text =
          DateTime.utc(1970, 1, 1 + i).toIso8601String().substring(0, 10);
      final read = parseStoredDate(text)!;
      expect(read, _before(text), reason: text);
      expect(read.isUtc, isFalse);
    }
  });

  test('unusual and broken texts read the same as before', () {
    for (final text in [
      '',
      ' ',
      'x',
      '2026',
      '2026-1-5',
      '20260105',
      '2026-01-05 ',
      ' 2026-01-05',
      '2026-01-05\n',
      '2026-01-05T23:59:59',
      '2026-01-05T23:59:59Z',
      '2026-01-05T23:59:59+14:00',
      '2026-02-29',
      '2026-02-31',
      '2026-13-01',
      '2026-00-00',
      '2026-99-99',
      '0000-01-01',
      '0050-06-01',
      '9999-12-31',
      '-2026-01-05',
      '+12026-01-05',
      '٢٠٢٦-٠١-٠٥',
    ]) {
      expect(parseStoredDate(text), _before(text), reason: '"$text"');
    }
  });
}
