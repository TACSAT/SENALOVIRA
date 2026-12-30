// EN: What a chosen export format will contain (EXP-6, issue #43), as pure data the
//     export screen puts into words. Every figure is read from the same record, and for
//     the day-by-day ledger from the same rows, that the file is written from.
//
//     Two families, because the files differ in kind. PDF, image, print, plain text and
//     the spreadsheet list each stay and visit with its details, planned ones included.
//     The day-by-day ledger lists dates over a fixed period, and holds no plan, name,
//     note or crossing detail.
//
//     The classes are sealed, so a new kind of file cannot be added without the screen
//     being made to describe it.
//
// FR: Ce que contiendra le format d'export choisi (EXP-6, issue n° 43), en données pures
//     que l'écran d'export met en mots. Chaque chiffre est lu dans la même fiche, et pour
//     le registre jour par jour dans les mêmes lignes, que celles dont le fichier est tiré.
//
//     Deux familles, car les fichiers diffèrent par nature. PDF, image, impression, texte
//     brut et tableur listent chaque séjour et visite avec ses détails, projets compris.
//     Le registre jour par jour liste des dates sur une période fixe, et ne contient ni
//     projet, ni nom, ni note, ni détail de passage.
//
//     Les classes sont scellées : aucun nouveau type de fichier ne peut être ajouté sans
//     que l'écran soit obligé de le décrire.

import 'package:snowbird_in_usa_tracker/logic/presence_record.dart';
import 'package:snowbird_in_usa_tracker/models/place.dart';

enum ExportFormat { pdf, text, image, csv, ledger, print }

sealed class ExportContents {
  // EN: Countries named in the file, in catalogue order, others after.
  // FR: Les pays nommés dans le fichier, dans l'ordre du catalogue, les autres après.
  final List<Place> countries;

  // EN: The first and last dates of the file's list; null when the list is empty.
  // FR: Les première et dernière dates de la liste du fichier ; null si elle est vide.
  final DateTime? from;
  final DateTime? to;

  // EN: Whether days worked go in, and whether some saved records could not be read.
  // FR: Si les jours travaillés y vont, et si des données n'ont pas pu être lues.
  final bool includesWork;
  final bool incomplete;

  const ExportContents._({
    required this.countries,
    required this.from,
    required this.to,
    required this.includesWork,
    required this.incomplete,
  });

  factory ExportContents.of(PresenceRecord record, ExportFormat format) =>
      switch (format) {
        ExportFormat.ledger => LedgerContents._of(record),
        ExportFormat.pdf ||
        ExportFormat.text ||
        ExportFormat.image ||
        ExportFormat.csv ||
        ExportFormat.print =>
          RecordContents._of(record),
      };

  static List<Place> _inOrder(Iterable<Place> places) {
    final found = {for (final p in places) p.country};
    return [
      for (final c in PlaceCatalog.countries)
        if (found.contains(c)) c,
      for (final c in found)
        if (!PlaceCatalog.countries.contains(c)) c,
    ];
  }
}

class RecordContents extends ExportContents {
  final int stays;
  final int visits;

  // EN: How many stays bring each personal detail with them.
  // FR: Combien de séjours apportent chaque détail personnel.
  final int names;
  final int notes;
  final int crossings;

  // EN: Purpose, job or contract: written only with days worked, but more telling than
  //     a number of days, so counted apart.
  // FR: But, emploi ou contrat : écrits seulement avec les jours travaillés, mais plus
  //     révélateurs qu'un nombre de jours, donc comptés à part.
  final int workDetails;

  final bool assumedHome;
  final bool showsSpt;

  const RecordContents._({
    required super.countries,
    required super.from,
    required super.to,
    required super.includesWork,
    required super.incomplete,
    required this.stays,
    required this.visits,
    required this.names,
    required this.notes,
    required this.crossings,
    required this.workDetails,
    required this.assumedHome,
    required this.showsSpt,
  }) : super._();

  factory RecordContents._of(PresenceRecord record) {
    final entries = record.entries;
    // EN: A stay with no departure runs to the record's date, or starts after it when
    //     it is a plan.
    // FR: Un séjour sans départ va jusqu'à la date de la fiche, ou commence après elle si
    //     c'est un projet.
    DateTime? last;
    for (final e in entries) {
      var end = e.stay == null ? e.date : e.stay!.departureDate ?? record.asOf;
      if (end.isBefore(e.date)) end = e.date;
      if (last == null || end.isAfter(last)) last = end;
    }
    final stays = record.trips;
    return RecordContents._(
      // EN: Places with a total are named too, e.g. a home with only assumed days.
      // FR: Les lieux ayant un total sont nommés aussi, p. ex. un domicile n'ayant que
      //     des jours présumés.
      countries: ExportContents._inOrder([
        for (final e in entries) e.place,
        for (final p in record.places) p.place,
      ]),
      from: entries.firstOrNull?.date,
      to: last,
      includesWork: record.includeWork,
      incomplete: record.incomplete,
      stays: stays.length,
      visits: record.visits.length,
      names: stays.where((t) => t.name != null).length,
      notes: stays.where((t) => t.notes != null).length,
      crossings: stays
          .where((t) => t.arrivalInfo != null || t.departureInfo != null)
          .length,
      workDetails: record.includeWork
          ? stays.where((t) => t.purpose != null || t.label != null).length
          : 0,
      assumedHome: record.places
          .any((p) => p.assumedLast365 > 0 || p.assumedThisYear > 0),
      showsSpt: record.showsSpt,
    );
  }
}

class LedgerContents extends ExportContents {
  // EN: Dates with a recorded place, dates assumed at home, and dates marked as not
  //     recorded. One date may be both of the first two (a home crossing day).
  // FR: Dates ayant un lieu enregistré, dates présumées au domicile, et dates marquées
  //     non enregistrées. Une date peut être des deux premières (jour de passage au
  //     domicile).
  final int recordedDays;
  final int assumedDays;
  final int notRecordedDays;

  const LedgerContents._({
    required super.countries,
    required super.from,
    required super.to,
    required super.includesWork,
    required super.incomplete,
    required this.recordedDays,
    required this.assumedDays,
    required this.notRecordedDays,
  }) : super._();

  factory LedgerContents._of(PresenceRecord record) {
    final rows = record.ledgerRows();
    return LedgerContents._(
      countries: ExportContents._inOrder([
        for (final r in rows) ...[
          ...r.anyPart,
          ...r.endOfDay,
          if (r.assumed != null) r.assumed!,
        ],
      ]),
      from: rows.firstOrNull?.date,
      to: rows.lastOrNull?.date,
      includesWork: record.includeWork,
      incomplete: record.incomplete,
      recordedDays: rows.where((r) => r.anyPart.isNotEmpty).length,
      assumedDays: rows.where((r) => r.assumed != null).length,
      notRecordedDays: rows.where((r) => r.notRecorded).length,
    );
  }
}
