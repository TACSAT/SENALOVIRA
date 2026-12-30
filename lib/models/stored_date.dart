// EN: Reads a stored calendar date, "YYYY-MM-DD", as local midnight.
//
//     Not DateTime.tryParse followed by taking the year, month and day: each of those
//     steps asks the phone for its time zone rules, which is slow on Apple devices
//     (about 40 microseconds a time, against less than 1 on Android). With 2,000 stays
//     that was half a second at every launch. Here the numbers are read from the text
//     and the time zone is asked once.
//
//     The result is the same for every text (test/logic/stored_date_test.dart): anything
//     that is not exactly this form goes through DateTime.tryParse as before. Null means
//     not a date.
// FR: Lit une date civile enregistrée, « AAAA-MM-JJ », comme minuit local.
//
//     Pas DateTime.tryParse suivi de la lecture de l'année, du mois et du jour : chacune
//     de ces étapes demande au téléphone ses règles de fuseau horaire, ce qui est lent
//     sur les appareils Apple (environ 40 microsecondes à chaque fois, contre moins de 1
//     sur Android). Avec 2 000 séjours, c'était une demi-seconde à chaque lancement. Ici,
//     les nombres sont lus dans le texte et le fuseau n'est demandé qu'une fois.
//
//     Le résultat est le même pour tout texte (test/logic/stored_date_test.dart) : ce qui
//     n'a pas exactement cette forme passe par DateTime.tryParse comme avant. Null
//     signifie que ce n'est pas une date.
DateTime? parseStoredDate(String text) {
  final match = _dateOnly.firstMatch(text);
  if (match != null) {
    return DateTime(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
    );
  }
  final parsed = DateTime.tryParse(text);
  return parsed == null
      ? null
      : DateTime(parsed.year, parsed.month, parsed.day);
}

final _dateOnly = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
