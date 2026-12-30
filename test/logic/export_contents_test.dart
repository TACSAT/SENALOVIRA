// EN: The export preview against the files themselves (EXP-6, issue #43). Each test builds
//     the real output, reads it back, and checks that the preview says the same: places,
//     period, how many lines, and which personal details. PDF, image and print come from
//     one document, whose text cannot be read back here; its content rules are those of
//     the plain text, and all of them are checked to share one preview.
// FR: L'aperçu d'export face aux fichiers eux-mêmes (EXP-6, issue n° 43). Chaque test
//     construit la vraie sortie, la relit, et vérifie que l'aperçu dit la même chose :
//     lieux, période, nombre de lignes, et détails personnels. PDF, image et impression
//     viennent d'un même document, dont le texte ne peut être relu ici ; ses règles de
//     contenu sont celles du texte brut, et il est vérifié que tous partagent un aperçu.

import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:snowbird_in_usa_tracker/l10n/app_localizations.dart';
import 'package:snowbird_in_usa_tracker/logic/export_contents.dart';
import 'package:snowbird_in_usa_tracker/logic/presence_record.dart';
import 'package:snowbird_in_usa_tracker/models/crossing_info.dart';
import 'package:snowbird_in_usa_tracker/models/day_visit.dart';
import 'package:snowbird_in_usa_tracker/models/home_base.dart';
import 'package:snowbird_in_usa_tracker/models/place.dart';
import 'package:snowbird_in_usa_tracker/models/trip.dart';
import 'package:snowbird_in_usa_tracker/models/work_plan.dart';
import 'package:snowbird_in_usa_tracker/services/record_text.dart';

// EN: Rows of a CSV file, quotes undone.
// FR: Les lignes d'un fichier CSV, guillemets retirés.
List<List<String>> _rows(String csv) => [
      for (final line in csv.split('\r\n'))
        [
          for (final m in RegExp(r'(?:^|,)(?:"((?:[^"]|"")*)"|([^,]*))')
              .allMatches(line))
            (m[1]?.replaceAll('""', '"') ?? m[2])!,
        ],
    ];

String _iso(DateTime? d) => d!.toIso8601String().substring(0, 10);

void main() {
  setUpAll(() => initializeDateFormatting());
  final asOf = DateTime(2026, 6, 15);
  final en = lookupAppLocalizations(const Locale('en'));
  final canada = Place.parse('CA');

  // EN: Built to make the two families differ: a stay older than the ledger's period, a
  //     plan beyond it, and names, notes, crossings and work spread over the stays.
  // FR: Construit pour que les deux familles diffèrent : un séjour antérieur à la période
  //     du registre, un projet au-delà, et noms, notes, passages et travail répartis.
  final stays = [
    Trip.create(
      arrivalDate: DateTime(2019, 1, 5),
      departureDate: DateTime(2019, 3, 1),
      status: TripStatus.actual,
      place: Place.mexico,
      name: 'OLDNAME',
    ),
    Trip.create(
      arrivalDate: DateTime(2026, 1, 5),
      departureDate: DateTime(2026, 3, 31),
      status: TripStatus.actual,
      place: Place.parse('US-FL'),
      name: 'WINTERNAME',
      notes: 'USNOTE',
      arrivalInfo: const CrossingInfo(location: 'LACOLLE'),
    ),
    Trip.create(
      arrivalDate: DateTime(2026, 4, 10),
      departureDate: DateTime(2026, 4, 20),
      status: TripStatus.actual,
      place: Place.parse('CA-ON'),
      notes: 'CANOTE',
      work: WorkPlan(weekdays: const {1, 2, 3, 4, 5}),
      label: 'JOBLABEL',
    ),
    Trip.create(
      arrivalDate: DateTime(2027, 1, 5),
      departureDate: DateTime(2027, 2, 5),
      status: TripStatus.planned,
      place: Place.unitedStates,
      name: 'PLANNAME',
    ),
  ];
  final visits = [
    DayVisit.create(
      date: DateTime(2026, 5, 2),
      place: Place.parse('US-NY'),
      status: TripStatus.actual,
    ),
  ];

  PresenceRecord record({
    Place? scope,
    bool work = false,
    HomeBase? home,
    List<Trip>? trips,
  }) =>
      PresenceRecord.build(
        trips: trips ?? stays,
        visits: visits,
        asOf: asOf,
        scope: scope,
        home: home,
        includeWork: work,
      );

  final home = HomeBase([
    HomePeriod(place: Place.parse('CA-QC'), from: DateTime(2025, 7, 1)),
  ]);

  for (final (label, scope, homeBase) in [
    ('all places', null, null),
    ('all places with a home', null, home),
    ('United States only', Place.unitedStates, null),
    ('Canada only', canada, null),
    ('Canada only with a home', canada, home),
  ]) {
    for (final work in [false, true]) {
      final what = '$label, work ${work ? 'on' : 'off'}';

      test('spreadsheet: $what', () {
        final r = record(scope: scope, work: work, home: homeBase);
        final c = ExportContents.of(r, ExportFormat.csv) as RecordContents;
        final rows = _rows(r.toCsv());
        final header = rows[4];
        final list = rows.skip(5).takeWhile((x) => x.length > 1).toList();
        int filled(List<String> columns) => list
            .where(
              (x) => columns.any((h) => x[header.indexOf(h)].isNotEmpty),
            )
            .length;

        final dayVisits = list.where((x) => x[0].startsWith('Day visit'));
        expect(c.visits, dayVisits.length);
        expect(c.stays, list.length - dayVisits.length);
        expect(c.names, filled(['Trip name']));
        expect(c.notes, filled(['Notes']));
        expect(c.crossings, filled(['Entry location', 'Exit location']));
        expect(_iso(c.from), list.first[2]);
        expect(
          _iso(c.to),
          list.map((x) => x[3]).reduce((a, b) => a.compareTo(b) > 0 ? a : b),
        );
        expect(
          {for (final p in c.countries) p.code},
          containsAll(
            list.map((x) => x[header.indexOf('Country code')]).toSet(),
          ),
        );
        expect(c.includesWork, header.contains('Days worked'));
        expect(
          c.workDetails,
          work ? filled(['Purpose', 'Job or contract']) : 0,
        );
        final all = r.toCsv();
        expect(c.showsSpt, all.contains('Substantial Presence figure'));
        expect(c.assumedHome, all.contains('assumed at home'));
      });

      test('plain text: $what', () {
        final r = record(scope: scope, work: work, home: homeBase);
        final c = ExportContents.of(r, ExportFormat.text) as RecordContents;
        final text = buildRecordText(r, strings: en, localeName: 'en');
        int times(String s) => s.allMatches(text).length;
        expect(c.stays, times('${en.recordColStatus}: '));
        expect(c.names, times('${en.recordTripName}: '));
        expect(c.notes, times('${en.recordNotes}: '));
        expect(c.crossings, times('Entry: '));
        expect(c.workDetails, times('${en.recordJobLabel}: '));
        expect(c.showsSpt, text.contains(en.recordSptLabel));
        expect(c.assumedHome, text.contains('Assumed at home'));
        for (final p in c.countries) {
          expect(text, contains(en.placeName(p.code)));
        }
        for (final p in [Place.unitedStates, canada, Place.mexico]) {
          if (!c.countries.contains(p)) {
            expect(text, isNot(contains(en.placeName(p.code))));
          }
        }
      });

      test('day-by-day ledger: $what', () {
        final r = record(scope: scope, work: work, home: homeBase);
        final c = ExportContents.of(r, ExportFormat.ledger) as LedgerContents;
        final file = r.toLedgerCsv();
        final rows = _rows(file);
        final header = rows[4];
        final days = rows.skip(5).toList();
        Iterable<String> column(String h) =>
            days.map((x) => x[header.indexOf(h)]);

        expect(_iso(c.from), days.first[0]);
        expect(_iso(c.to), days.last[0]);
        expect(c.from, DateTime(2024));
        expect(c.to, asOf);
        final codes = column('Any part of the day: place codes');
        expect(c.recordedDays, codes.where((x) => x.isNotEmpty).length);
        expect(
          c.assumedDays,
          column('Assumed at home').where((x) => x.isNotEmpty).length,
        );
        expect(
          c.notRecordedDays,
          column('Not recorded').where((x) => x == 'yes').length,
        );
        expect(c.includesWork, header.contains('Worked in'));
        expect(
          {for (final p in c.countries) p.code},
          {
            for (final x in codes)
              if (x.isNotEmpty)
                for (final code in x.split('; ')) code.split('-').first,
            if (c.assumedDays > 0) 'CA',
          },
        );
        // EN: What the preview says is left out really is.
        // FR: Ce que l'aperçu dit exclu l'est vraiment.
        for (final private in [
          'OLDNAME', 'WINTERNAME', 'PLANNAME', //
          'USNOTE', 'CANOTE', 'LACOLLE', 'JOBLABEL', '2027-',
        ]) {
          expect(file, isNot(contains(private)));
        }
      });
    }
  }

  test('the ledger and the record of the same data differ as the files do', () {
    final r = record();
    final list = ExportContents.of(r, ExportFormat.pdf);
    final ledger = ExportContents.of(r, ExportFormat.ledger);
    expect((list.from, list.to), (DateTime(2019, 1, 5), DateTime(2027, 2, 5)));
    expect((ledger.from, ledger.to), (DateTime(2024), asOf));
    expect(list.countries, contains(Place.mexico));
    expect(ledger.countries, isNot(contains(Place.mexico)));
  });

  test('every format but the ledger is described as the record', () {
    final r = record();
    for (final f in ExportFormat.values) {
      expect(
        ExportContents.of(r, f),
        f == ExportFormat.ledger
            ? isA<LedgerContents>()
            : isA<RecordContents>(),
      );
    }
  });

  test('a stay with no departure runs to the record date', () {
    final open = Trip.create(
      arrivalDate: DateTime(2026, 6, 1),
      departureDate: null,
      status: TripStatus.actual,
    );
    expect(
      ExportContents.of(record(trips: [open]), ExportFormat.pdf).to,
      asOf,
    );
  });
}
