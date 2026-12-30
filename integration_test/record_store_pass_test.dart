// EN: The records database on the phone's OWN SQLite, which differs from the one the
//     tests on the computer use. It works in a temporary folder and never touches the
//     app's data. Run: flutter test integration_test/record_store_pass_test.dart -d <device>
// FR: La base de données des enregistrements avec le SQLite du TÉLÉPHONE, différent de
//     celui des tests sur l'ordinateur. Travaille dans un dossier temporaire et ne touche
//     jamais aux données de l'appli. Lancer :
//     flutter test integration_test/record_store_pass_test.dart -d <appareil>

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snowbird_in_usa_tracker/models/trip.dart';
import 'package:snowbird_in_usa_tracker/services/record_files.dart';
import 'package:snowbird_in_usa_tracker/services/record_store.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late String path;

  setUp(() async {
    dir = await (await getTemporaryDirectory()).createTemp('store-pass');
    path = p.join(dir.path, 'records.db');
  });
  tearDown(() => dir.delete(recursive: true));

  Future<void> fill() async {
    final store = await RecordStore.open(databaseFactory, path);
    await store.save(RecordKind.stays, {
      for (var i = 0; i < 2000; i++)
        '$i': jsonEncode({'id': '$i', 'n': 'secret-note'}),
    });
    await store.close();
  }

  testWidgets('saves, reopens, checks and really deletes', (_) async {
    final watch = Stopwatch()..start();
    await fill();
    debugPrint('PASS 2,000 stays saved in ${watch.elapsedMilliseconds} ms');
    watch.reset();
    expect(
      await RecordStore.inspect(databaseFactory, path),
      RecordFileState.sound,
    );
    debugPrint('PASS file checked in ${watch.elapsedMilliseconds} ms');
    watch.reset();
    final store = await RecordStore.open(databaseFactory, path);
    expect(await store.read(RecordKind.stays), hasLength(2000));
    debugPrint('PASS opened and read in ${watch.elapsedMilliseconds} ms');
    await store.save(RecordKind.stays, {});
    await store.close();
    expect(
      latin1.decode(await File(path).readAsBytes()).contains('secret-note'),
      isFalse,
    );
    expect(
      [for (final f in dir.listSync()) p.basename(f.path)],
      ['records.db'],
    );
  });

  // EN: The whole path on the phone: copy from the settings file, damage at rest, damage
  //     while open. Preferences are simulated; the files are real.
  // FR: Tout le parcours sur le téléphone : copie du fichier de réglages, dommage au
  //     repos, dommage pendant l'utilisation. Les préférences sont simulées ; les
  //     fichiers sont vrais.
  testWidgets('the switch: copy, recovery, rebuild', (_) async {
    Trip stay(int i) => Trip.create(
          arrivalDate: DateTime(2020, 1, 1 + i),
          departureDate: DateTime(2020, 1, 1 + i),
          status: TripStatus.actual,
          notes: 'n' * 200,
        );
    final stays = [for (var i = 0; i < 2000; i++) stay(i)];
    SharedPreferences.setMockInitialValues({
      'snowbird.trips.v1': jsonEncode([for (final s in stays) s.toJson()]),
    });
    final prefs = await SharedPreferences.getInstance();
    final files = RecordFiles(databaseFactory, dir.path);
    Future<StorageService> launch(String what) async {
      final watch = Stopwatch()..start();
      final s = await StorageService.open(prefs, () async => files);
      s.loadTrips();
      debugPrint('PASS $what: ${watch.elapsedMilliseconds} ms');
      return s;
    }

    void damage() {
      final bytes = File(path).readAsBytesSync()..fillRange(0, 100, 0);
      File(path).writeAsBytesSync(bytes, flush: true);
    }

    expect(
      (await launch('first launch, copying')).loadTrips(),
      hasLength(2000),
    );
    final second = await launch('normal launch');
    expect(second.loadTrips(), hasLength(2000));
    expect(second.recordsProblem, StorageLoadProblem.none);
    expect(prefs.containsKey('snowbird.trips.v1'), isFalse);

    damage();
    final third = await launch('launch after damage');
    expect(third.loadTrips(), hasLength(2000));
    expect(third.recordsProblem, StorageLoadProblem.recovered);

    damage();
    await third.saveTrips([...stays, stay(3000)]);
    final last = await launch('launch after damage while open');
    debugPrint(
        'PASS after damage while open: ${last.loadTrips().length} stays, '
        '${last.recordsProblem.name}');
    expect(last.loadTrips().length, greaterThanOrEqualTo(2000));
  });

  // EN: The reason inspect() works on a copy. The last lines record what the phone does
  //     to a damaged file opened directly: on Android it is expected to be deleted.
  // FR: La raison pour laquelle inspect() travaille sur une copie. Les dernières lignes
  //     consignent ce que le téléphone fait d'un fichier abîmé ouvert directement : sur
  //     Android, il devrait être supprimé.
  testWidgets('a damaged file is recognised and survives', (_) async {
    await fill();
    final sound = await File(path).readAsBytes();
    final cases = {
      'header lost': [...List.filled(100, 0), ...sound.skip(100)],
      'cut in half': sound.sublist(0, sound.length ~/ 2),
      'pages overwritten': [
        ...sound.take(4096),
        ...List.filled(4096 * 5, 0xA5),
        ...sound.skip(4096 * 6),
      ],
      'not a database': utf8.encode('hello' * 500),
    };
    for (final MapEntry(key: name, value: bytes) in cases.entries) {
      await File(path).writeAsBytes(bytes, flush: true);
      expect(
        await RecordStore.inspect(databaseFactory, path),
        RecordFileState.damaged,
        reason: name,
      );
      expect(await File(path).readAsBytes(), bytes, reason: name);

      try {
        await (await RecordStore.open(databaseFactory, path)).close();
        debugPrint('PASS $name: direct opening did not fail');
      } catch (e) {
        debugPrint('PASS $name: direct opening failed: ${e.runtimeType}');
      }
      final left = await File(path).exists() &&
          listEquals(await File(path).readAsBytes(), bytes);
      debugPrint('PASS $name: file intact after direct opening: $left');
    }
  });
}
