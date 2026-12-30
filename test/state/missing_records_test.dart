// EN: The warning about missing records lasts as long as they are missing (R1, FR-13):
//     through a save and a restart, until the user says they have checked, or the app
//     is updated. The damaged original is kept throughout.
// FR: L'avertissement de données manquantes dure tant qu'elles manquent (R1, FR-13) :
//     après un enregistrement et un redémarrage, jusqu'à ce que l'utilisateur dise
//     avoir vérifié, ou que l'appli soit mise à jour. L'original abîmé est gardé tout
//     du long.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snowbird_in_usa_tracker/models/day_visit.dart';
import 'package:snowbird_in_usa_tracker/models/place.dart';
import 'package:snowbird_in_usa_tracker/models/trip.dart';
import 'package:snowbird_in_usa_tracker/services/record_store.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:snowbird_in_usa_tracker/state/trip_repository.dart';

import '../support/test_storage.dart';

const _trips = 'snowbird.trips.v1';
const _visits = 'snowbird.visits.v1';

Trip _stay(int month) => Trip.create(
      arrivalDate: DateTime(2026, month),
      departureDate: DateTime(2026, month, 5),
      status: TripStatus.actual,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;

  Future<void> given(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    prefs = await SharedPreferences.getInstance();
  }

  // EN: As a new launch would read it.
  // FR: Comme le lirait un nouveau lancement.
  Future<TripRepository> launch() async => TripRepository(
        await openStorage(prefs),
        now: () => DateTime(2026, 12, 29),
      );

  Future<List<String>> aside(RecordKind kind) =>
      phoneOf(prefs).store!.readSetAside(kind);

  final damaged = jsonEncode([
    _stay(1).toJson(),
    {'id': 5},
  ]);

  test('it survives a save and a restart, until the user has checked',
      () async {
    await given({_trips: damaged});
    final first = await launch();
    expect(first.recordsProblem, StorageLoadProblem.unreadable);
    await first.addTrip(_stay(2));
    expect(first.recordsProblem, StorageLoadProblem.unreadable);

    final second = await launch();
    expect(second.tripCount, 2);
    expect(second.recordsProblem, StorageLoadProblem.unreadable);

    var told = 0;
    second.addListener(() => told++);
    await second.confirmRecordsChecked();
    expect(told, 1);
    expect(second.recordsProblem, StorageLoadProblem.none);
    expect((await launch()).recordsProblem, StorageLoadProblem.none);
    expect(await aside(RecordKind.stays), [damaged]);
  });

  test('checking before any save keeps the original and the good records',
      () async {
    await given({_trips: damaged, _visits: '[{"id":'});
    final repo = await launch();
    await repo.confirmRecordsChecked();
    expect(repo.recordsProblem, StorageLoadProblem.none);
    final next = await launch();
    expect(next.recordsProblem, StorageLoadProblem.none);
    expect(next.tripCount, 1);
    expect(await aside(RecordKind.stays), [damaged]);
    expect(await aside(RecordKind.visits), ['[{"id":']);
  });

  test('new damage brings the warning back', () async {
    await given({_trips: damaged});
    await (await launch()).confirmRecordsChecked();
    await phoneOf(prefs).store!.database.insert(
      'visits',
      {'id': 'x', 'data': 'broken'},
    );
    final repo = await launch();
    expect(repo.recordsProblem, StorageLoadProblem.unreadable);
    await repo.addVisit(
      DayVisit.create(
        date: DateTime(2026, 6, 9),
        place: Place.unitedStates,
        status: TripStatus.actual,
      ),
    );
    expect((await launch()).recordsProblem, StorageLoadProblem.unreadable);
  });

  test('data from a newer version cannot be declared checked', () async {
    final raw = jsonEncode({'schemaVersion': 999, 'trips': <Object>[]});
    await given({_trips: raw});
    final repo = await launch();
    expect(repo.recordsProblem, StorageLoadProblem.newerVersion);
    await repo.confirmRecordsChecked();
    expect(repo.recordsProblem, StorageLoadProblem.newerVersion);
    expect(prefs.getString(_trips), raw);
  });

  test('damaged alerts and clean data raise no warning', () async {
    await given({'snowbird.alerts.v1': '[{"id":5}]'});
    final storage = await openStorage(prefs)
      ..loadAlerts();
    expect(storage.loadProblem, StorageLoadProblem.unreadable);
    expect(storage.recordsProblem, StorageLoadProblem.none);
    expect((await launch()).recordsProblem, StorageLoadProblem.none);
  });

  test('a refused write leaves the warning up', () async {
    await given({_trips: damaged});
    final repo = await launch();
    await phoneOf(prefs).refuseWrites(true);
    await expectLater(
      repo.confirmRecordsChecked(),
      throwsA(isA<StorageWriteException>()),
    );
    expect(repo.recordsProblem, StorageLoadProblem.unreadable);
  });

  test('a wrong-typed value does not stop the app', () async {
    await given({
      '$_trips.quarantine': 'text',
      'snowbird.flags.missingChecked.v1': 'text',
    });
    expect((await launch()).recordsProblem, StorageLoadProblem.none);
  });
}
