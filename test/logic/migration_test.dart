// EN: Migration to schema version 3 (REQUIREMENTS-places.md section 12). The
//     promise under test: every United States count and the Substantial Presence
//     figure are IDENTICAL before and after (MIG-1). "Before" is the frozen copy
//     of the old engine in test/support; "after" is today's code reading the same
//     stored text through StorageService. Hundreds of random histories are
//     compared, not a handful of hand-picked ones.
// FR: Migration vers la version 3 du schéma (REQUIREMENTS-places.md, section 12).
//     La promesse testée : chaque total des États-Unis et le chiffre de présence
//     substantielle sont IDENTIQUES avant et après (MIG-1). « Avant » est la copie
//     figée de l'ancien moteur dans test/support ; « après » est le code actuel
//     lisant le même texte enregistré par StorageService. Des centaines
//     d'historiques aléatoires sont comparés, pas quelques cas choisis à la main.

import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snowbird_in_usa_tracker/logic/day_counter.dart';
import 'package:snowbird_in_usa_tracker/logic/presence_ledger.dart';
import 'package:snowbird_in_usa_tracker/models/place.dart';
import 'package:snowbird_in_usa_tracker/models/trip.dart';
import 'package:snowbird_in_usa_tracker/services/record_store.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';

import '../support/legacy_day_counter.dart';
import '../support/legacy_trip.dart';
import '../support/test_storage.dart';

const _key = 'snowbird.trips.v1';
final _today = DateTime(2026, 11, 26);

// EN: A random old-format history: actual trips in sequence (some sharing a
//     border day, perhaps one still open), planned trips anywhere, all US.
// FR: Un historique aléatoire à l'ancien format : séjours réels à la suite
//     (certains partageant un jour de frontière, peut-être un encore ouvert),
//     séjours planifiés n'importe où, tous aux États-Unis.
List<LegacyTrip> _legacyHistory(Random r) {
  final trips = <LegacyTrip>[];
  var day = DateTime(2022, 1, 1 + r.nextInt(500));
  final count = r.nextInt(30);
  for (var i = 0; i < count && day.isBefore(_today); i++) {
    var end = DateTime(day.year, day.month, day.day + r.nextInt(120));
    if (end.isAfter(_today)) end = _today;
    final open = i == count - 1 && r.nextBool();
    trips.add(
      LegacyTrip.create(
        arrivalDate: day,
        departureDate: open ? null : end,
        status: LegacyTripStatus.actual,
        name: r.nextBool() ? 'Trip $i' : null,
      ),
    );
    if (open) break;
    day = DateTime(end.year, end.month, end.day + r.nextInt(3) * r.nextInt(60));
  }
  for (var i = r.nextInt(4); i > 0; i--) {
    final start = DateTime(2025, 1, 1 + r.nextInt(900));
    trips.add(
      LegacyTrip.create(
        arrivalDate: start,
        departureDate:
            DateTime(start.year, start.month, start.day + r.nextInt(90)),
        status: LegacyTripStatus.planned,
      ),
    );
  }
  return trips..shuffle(r);
}

Future<(StorageService, SharedPreferences)> _load(String raw) async {
  SharedPreferences.setMockInitialValues({_key: raw});
  final prefs = await SharedPreferences.getInstance();
  return (await openStorage(prefs), prefs);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const actual = {LegacyTripStatus.actual};
  const both = {LegacyTripStatus.actual, LegacyTripStatus.planned};
  const newActual = {TripStatus.actual};
  const newBoth = {TripStatus.actual, TripStatus.planned};

  test('every US count and the SPT are identical after migration (MIG-1)',
      () async {
    final r = Random(2026);
    for (var n = 0; n < 300; n++) {
      final old = _legacyHistory(r);
      final raw = n.isEven
          ? jsonEncode({
              'schemaVersion': 2,
              'trips': [for (final t in old) t.toJson()],
            })
          // EN: Version 1 was a bare list; it must migrate too.
          // FR: La version 1 était une simple liste ; elle doit migrer aussi.
          : jsonEncode([for (final t in old) t.toJson()]);
      final (storage, _) = await _load(raw);
      final migrated = storage.loadTrips();
      expect(storage.loadProblem, StorageLoadProblem.none);
      expect(migrated, hasLength(old.length));
      expect(migrated.every((t) => t.place == Place.unitedStates), isTrue);

      for (var year = 2022; year <= 2028; year++) {
        for (final (o, s) in [(actual, newActual), (both, newBoth)]) {
          expect(
            DayCounter.countDaysInCalendarYear(
              trips: migrated,
              year: year,
              asOf: _today,
              includeStatuses: s,
            ),
            LegacyDayCounter.countDaysInCalendarYear(
              trips: old,
              year: year,
              asOf: _today,
              includeStatuses: o,
            ),
            reason: 'year $year, history $n',
          );
        }
      }
      for (final window in [1, 30, 180, 365, 1095]) {
        expect(
          DayCounter.countDaysInLastDays(
            trips: migrated,
            days: window,
            today: _today,
          ),
          LegacyDayCounter.countDaysInLastDays(
            trips: old,
            days: window,
            today: _today,
          ),
        );
      }
      final sptNew =
          DayCounter.substantialPresence(trips: migrated, asOf: _today);
      final sptOld =
          LegacyDayCounter.substantialPresence(trips: old, asOf: _today);
      expect(sptNew.totalSixths, sptOld.totalSixths, reason: 'history $n');
      expect(sptNew.formatted, sptOld.formatted);
      expect(
        DayCounter.firstDateReachingThreshold(
          trips: migrated,
          thresholdDays: 120,
          windowDays: 365,
          from: DateTime(2023),
        ),
        LegacyDayCounter.firstDateReachingThreshold(
          trips: old,
          thresholdDays: 120,
          windowDays: 365,
          from: DateTime(2023),
        ),
      );
      expect(
        DayCounter.lastDeparture(trips: migrated),
        LegacyDayCounter.lastDeparture(trips: old),
      );

      // EN: And the new engine, by its default convention, agrees as well.
      // FR: Et le nouveau moteur, selon sa convention par défaut, concorde aussi.
      final ledger = PresenceLedger.build(
        stays: migrated,
        from: DateTime(2022),
        to: DateTime(2026, 12, 31),
        today: _today,
      );
      expect(
        ledger.daysIn(Place.unitedStates, start: DateTime(2026)),
        LegacyDayCounter.countDaysInCalendarYear(
          trips: old,
          year: 2026,
          asOf: _today,
        ),
      );
      expect(
        ledger.regionNotRecorded(Place.unitedStates),
        ledger.daysIn(Place.unitedStates),
      );
    }
  });

  group('storage', () {
    final oldTrip = LegacyTrip.create(
      arrivalDate: DateTime(2026, 1, 1),
      departureDate: DateTime(2026, 1, 10),
      status: LegacyTripStatus.actual,
    );
    final v2 = jsonEncode({
      'schemaVersion': 2,
      'trips': [oldTrip.toJson()],
    });

    test('version 2 data is copied with places; the old copy is not changed',
        () async {
      final (storage, prefs) = await _load(v2);
      expect(storage.loadTrips().single.place, Place.unitedStates);
      expect(storage.loadedOlderTrips, isTrue);
      expect(prefs.getString(_key), v2);
      final row = (await phoneOf(prefs).store!.read(RecordKind.stays)).single;
      expect((jsonDecode(row) as Map)['place'], 'US');
      final reread = (await openStorage(prefs)).loadTrips().single;
      expect(reread.arrivalDate, DateTime(2026, 1, 1));
      expect(reread.departureDate, DateTime(2026, 1, 10));
    });

    test('version 3 data keeps its places and brings no "what is new" note',
        () async {
      final (storage, _) = await _load(
        jsonEncode({
          'schemaVersion': 3,
          'trips': [
            {...oldTrip.toJson(), 'place': 'CA-ON'},
          ],
        }),
      );
      expect(storage.loadTrips().single.place, Place.parse('CA-ON'));
      expect(storage.loadedOlderTrips, isFalse);
    });

    test('data from a newer version is still refused, not overwritten',
        () async {
      final raw = jsonEncode({'schemaVersion': 4, 'trips': <Object>[]});
      final (storage, prefs) = await _load(raw);
      expect(storage.loadTrips(), isEmpty);
      expect(storage.loadProblem, StorageLoadProblem.newerVersion);
      await expectLater(
        storage.saveTrips(const []),
        throwsA(isA<StorageWriteException>()),
      );
      expect(prefs.getString(_key), raw);
    });
  });
}
