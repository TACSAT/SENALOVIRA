// EN: The move to the database, on real files (DATABASE-DESIGN.md): the copy from the
//     settings file, a phone that stops at any moment, damaged files, the spare, and a
//     device that refuses. One rule everywhere: no record is lost or doubled without
//     the user being told.
// FR: Le passage à la base de données, sur de vrais fichiers (DATABASE-DESIGN.md) : la
//     copie depuis le fichier de réglages, un téléphone qui s'arrête à tout moment, des
//     fichiers abîmés, le double, et un appareil qui refuse. Une règle partout : aucune
//     donnée n'est perdue ni doublée sans que l'utilisateur soit prévenu.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snowbird_in_usa_tracker/logic/input_limits.dart';
import 'package:snowbird_in_usa_tracker/models/crossing_info.dart';
import 'package:snowbird_in_usa_tracker/models/day_visit.dart';
import 'package:snowbird_in_usa_tracker/models/place.dart';
import 'package:snowbird_in_usa_tracker/models/trip.dart';
import 'package:snowbird_in_usa_tracker/services/record_files.dart';
import 'package:snowbird_in_usa_tracker/services/record_store.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _stays = 'snowbird.trips.v1';
const _home = '{"enabled":true,"periods":[{"place":"CA-QC","from":null}]}';

Trip _stay(int month, {String? notes}) => Trip.create(
      arrivalDate: DateTime(2026, month),
      departureDate: DateTime(2026, month, 5),
      status: TripStatus.actual,
      notes: notes,
    );

String _oldList(List<Trip> stays) => jsonEncode({
      'schemaVersion': 3,
      'trips': [for (final s in stays) s.toJson()],
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory root;
  late SharedPreferences prefs;
  var folders = 0;

  setUp(() async => root = await Directory.systemTemp.createTemp('switch'));
  tearDown(() => root.delete(recursive: true));

  Future<void> given(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    prefs = await SharedPreferences.getInstance();
  }

  Directory folder() => Directory(p.join(root.path, 'phone${folders++}'));
  RecordFiles filesIn(Directory dir) =>
      RecordFiles(databaseFactoryFfi, dir.path);
  Future<StorageService> launch(RecordFiles files) =>
      StorageService.open(prefs, () async => files);

  void copyFolder(Directory from, Directory to) {
    to.createSync(recursive: true);
    if (!from.existsSync()) return;
    for (final item in from.listSync(recursive: true)) {
      final target = p.join(to.path, p.relative(item.path, from: from.path));
      if (item is Directory) Directory(target).createSync(recursive: true);
      if (item is File) {
        File(target).parent.createSync(recursive: true);
        item.copySync(target);
      }
    }
  }

  Set<String> ids(StorageService s) => {for (final t in s.loadTrips()) t.id};
  List<String> damagedIn(Directory dir) {
    final aside = Directory(p.join(dir.path, 'not-in-backup', 'damaged'));
    return aside.existsSync()
        ? [for (final f in aside.listSync()) f.path]
        : const [];
  }

  bool holds(String path, String text) =>
      File(path).existsSync() &&
      latin1.decode(File(path).readAsBytesSync()).contains(text);

  void damage(String path) {
    final bytes = File(path).readAsBytesSync();
    File(path).writeAsBytesSync([...List.filled(100, 0), ...bytes.skip(100)]);
  }

  final a = _stay(1), b = _stay(2), c = _stay(3);

  group('the copy', () {
    test('everything moves; the old copy goes at the next clean launch',
        () async {
      await given({
        _stays: _oldList([a, b]),
        '$_stays.quarantine': ['an old original'],
        'snowbird.flags.missingChecked.v1': 1,
        'snowbird.home.v1': _home,
        'snowbird.settings.locale.v1': 'fr',
      });
      final dir = folder();
      final first = await launch(filesIn(dir));
      expect(ids(first), {a.id, b.id});
      expect(first.homeBaseJson, _home);
      expect(first.loadProblem, StorageLoadProblem.none);
      expect(first.recordsProblem, StorageLoadProblem.none);
      expect(prefs.containsKey(_stays), isTrue);

      final second = await launch(filesIn(dir));
      expect(ids(second), {a.id, b.id});
      expect(second.homeBaseJson, _home);
      expect(second.recordsProblem, StorageLoadProblem.none);
      expect(prefs.getKeys(), {'snowbird.settings.locale.v1'});
      final kept = await RecordStore.open(
        databaseFactoryFfi,
        p.join(dir.path, 'records.db'),
      );
      expect(await kept.readSetAside(RecordKind.stays), ['an old original']);
      await kept.close();
    });

    test('two old records with one id both survive', () async {
      final twin = {...b.toJson(), 'id': a.id};
      await given({
        _stays: jsonEncode([a.toJson(), twin]),
      });
      final s = await launch(filesIn(folder()));
      expect(s.loadTrips().map((t) => t.arrivalDate.month), [1, 2]);
      expect(ids(s), hasLength(2));
    });

    test('a list from a newer app: nothing copied, nothing removed', () async {
      final newer = jsonEncode({'schemaVersion': 9, 'visits': <Object>[]});
      await given({
        _stays: _oldList([a]),
        'snowbird.visits.v1': newer,
      });
      final dir = folder();
      for (var i = 0; i < 2; i++) {
        final s = await launch(filesIn(dir));
        expect(ids(s), {a.id});
        expect(s.recordsProblem, StorageLoadProblem.newerVersion);
        await expectLater(
          s.saveTrips([a, b]),
          throwsA(isA<StorageWriteException>()),
        );
        expect(prefs.getString('snowbird.visits.v1'), newer);
      }
    });

    test('a copy that does not match is not trusted, then made again',
        () async {
      await given({
        _stays: _oldList([a, b]),
      });
      final dir = folder();
      final s = await launch(_LosingFiles(databaseFactoryFfi, dir.path));
      expect(ids(s), {a.id, b.id}, reason: 'the old records are shown');
      await expectLater(
        s.saveTrips([a]),
        throwsA(isA<StorageWriteException>()),
      );
      final again = await launch(filesIn(dir));
      expect(ids(again), {a.id, b.id});
      await again.saveTrips([a, b, c]);
      expect(ids(again), hasLength(3));
    });

    test('a backup from before the change is copied again', () async {
      await given({
        _stays: _oldList([a]),
      });
      await launch(filesIn(folder()));
      expect(ids(await launch(filesIn(folder()))), {a.id});
    });
  });

  // EN: The folder is photographed around every step that changes a file. Each picture
  //     is what a dead battery at that moment leaves; the app must open from all of
  //     them.
  // FR: Le dossier est photographié autour de chaque étape qui change un fichier. Chaque
  //     image est ce que laisse une batterie vide à cet instant ; l'appli doit s'ouvrir
  //     à partir de toutes.
  group('stopped at any step', () {
    Future<List<Directory>> pictures(
      Directory dir,
      Future<void> Function(RecordFiles files) action,
    ) async {
      final taken = <Directory>[];
      void take() {
        final picture = folder();
        copyFolder(dir, picture);
        taken.add(picture);
      }

      take();
      await action(filesIn(dir)..onStep = take);
      take();
      return taken;
    }

    test('the copy loses and doubles nothing', () async {
      final old = {
        _stays: _oldList([a, b]),
        'snowbird.home.v1': _home,
      };
      await given(old);
      final taken = await pictures(folder(), launch);
      expect(taken.length, greaterThan(4));
      for (final (i, picture) in taken.indexed) {
        await given(old);
        for (var again = 0; again < 2; again++) {
          final s = await launch(filesIn(picture));
          expect(ids(s), {a.id, b.id}, reason: 'picture $i, launch $again');
          expect(s.loadTrips(), hasLength(2));
          expect(s.homeBaseJson, _home);
          expect(s.recordsProblem, StorageLoadProblem.none);
        }
      }
    });

    test('a recovery from the spare is finished, and always announced',
        () async {
      await given({
        _stays: _oldList([a, b]),
      });
      final dir = folder();
      await launch(filesIn(dir));
      await launch(filesIn(dir));
      expect(prefs.containsKey(_stays), isFalse);
      damage(p.join(dir.path, 'records.db'));
      final taken = await pictures(dir, launch);
      expect(taken.length, greaterThan(6));
      for (final (i, picture) in taken.indexed) {
        for (var again = 0; again < 2; again++) {
          final s = await launch(filesIn(picture));
          expect(ids(s), {a.id, b.id}, reason: 'picture $i, launch $again');
          expect(
            s.recordsProblem,
            StorageLoadProblem.recovered,
            reason: 'picture $i, launch $again',
          );
        }
        expect(damagedIn(picture), hasLength(1), reason: 'picture $i');
      }
    });

    test('a rebuild while open keeps the last saved state or the new one',
        () async {
      await given({
        _stays: _oldList([a, b]),
      });
      final dir = folder();
      await launch(filesIn(dir));
      final taken = await pictures(dir, (files) async {
        final s = await launch(files);
        damage(files.path);
        await s.saveTrips([a, b, c]);
        expect(ids(s), {a.id, b.id, c.id});
      });
      for (final (i, picture) in taken.indexed) {
        final s = await launch(filesIn(picture));
        expect(ids(s), containsAll([a.id, b.id]), reason: 'picture $i');
      }
    });
  });

  group('damage', () {
    Future<(Directory, RecordFiles)> phone() async {
      await given({
        _stays: _oldList([a, b]),
      });
      final dir = folder();
      await launch(filesIn(dir));
      await launch(filesIn(dir));
      return (dir, filesIn(dir));
    }

    test('without a spare the app opens empty, says so, and can be used',
        () async {
      final (dir, files) = await phone();
      damage(files.path);
      final before = File(files.path).readAsBytesSync();
      File(files.spare).deleteSync();
      final s = await launch(files);
      expect(ids(s), isEmpty);
      expect(s.loadProblem, StorageLoadProblem.recovered);
      expect(File(damagedIn(dir).single).readAsBytesSync(), before);
      await s.saveTrips([c]);
      await s.setMissingRecordsChecked();
      final next = await launch(files);
      expect(ids(next), {c.id});
      expect(next.recordsProblem, StorageLoadProblem.none);
      expect(damagedIn(dir), hasLength(1), reason: 'the original is kept');
    });

    test('a damaged spare is moved aside too', () async {
      final (dir, files) = await phone();
      damage(files.path);
      damage(files.spare);
      final s = await launch(files);
      expect(ids(s), isEmpty);
      expect(s.recordsProblem, StorageLoadProblem.recovered);
      expect(damagedIn(dir), hasLength(2));
    });

    test('a second damage is announced again after the first was checked',
        () async {
      final (_, files) = await phone();
      damage(files.path);
      final first = await launch(files);
      await first.setMissingRecordsChecked();
      expect((await launch(files)).recordsProblem, StorageLoadProblem.none);
      damage(files.path);
      expect(
        (await launch(files)).recordsProblem,
        StorageLoadProblem.recovered,
      );
    });

    test('one bad row is set aside and the others load', () async {
      final (_, files) = await phone();
      final raw = await RecordStore.open(databaseFactoryFfi, files.path);
      await raw.database.insert('stays', {'id': 'x', 'data': '{"id":"x"}'});
      await raw.close();
      final s = await launch(files);
      expect(ids(s), {a.id, b.id});
      expect(s.loadProblem, StorageLoadProblem.unreadable);
      final next = await launch(files);
      expect(next.loadProblem, StorageLoadProblem.none);
      expect(next.recordsProblem, StorageLoadProblem.unreadable);
    });

    test('a file from a newer app is shown to nobody and never written',
        () async {
      final (dir, files) = await phone();
      final raw = await RecordStore.open(databaseFactoryFfi, files.path);
      await raw.saveState({'format': '${StorageService.schemaVersion + 1}'});
      await raw.close();
      final before = File(files.path).readAsBytesSync();
      final s = await launch(files);
      expect(s.recordsProblem, StorageLoadProblem.newerVersion);
      await expectLater(
        s.saveTrips([]),
        throwsA(isA<StorageWriteException>()),
      );
      expect(File(files.path).readAsBytesSync(), before);
      expect(damagedIn(dir), isEmpty);
    });
  });

  group('the spare', () {
    test('forgets a deleted or edited record at once', () async {
      const words = 'Clinique-Privee-Lausanne';
      await given({
        _stays: _oldList([a, _stay(4, notes: words)]),
      });
      final files = filesIn(folder());
      final s = await launch(files);
      expect(holds(files.spare, words), isTrue);
      await s.saveTrips([a]);
      expect(holds(files.spare, words), isFalse);
      expect(holds(files.path, words), isFalse);

      final noted = a.copyWith(notes: words);
      await s.saveTrips([noted]);
      await s.saveTrips([a]);
      expect(holds(files.spare, words), isFalse);
      expect(
        await RecordStore.inspect(databaseFactoryFfi, files.spare),
        RecordFileState.sound,
      );
    });

    // EN: The folder of the spare is made read-only: the records file can be written,
    //     but no copy can be made, as on a phone that is nearly full.
    // FR: Le dossier du double est mis en lecture seule : le fichier des
    //     enregistrements peut être écrit, mais aucune copie ne peut être faite, comme
    //     sur un téléphone presque plein.
    test('a phone without room for copies still opens and saves', () async {
      await given({
        _stays: _oldList([a, b]),
      });
      final files = filesIn(folder());
      await launch(files);
      final local = p.dirname(files.spare);
      await Process.run('chmod', ['555', local]);
      addTearDown(() => Process.run('chmod', ['755', local]));
      final s = await launch(files);
      expect(ids(s), {a.id, b.id});
      await s.saveTrips([a, b, c]);
      await Process.run('chmod', ['755', local]);
      expect(ids(await launch(files)), {a.id, b.id, c.id});
    });
  });

  test('no folder at all: the old records show, and nothing is saved',
      () async {
    await given({
      _stays: _oldList([a]),
    });
    final s = await StorageService.open(
      prefs,
      () async => throw const FileSystemException('no folder'),
    );
    expect(ids(s), {a.id});
    expect(s.recordsProblem, StorageLoadProblem.unreadable);
    await expectLater(s.saveTrips([]), throwsA(isA<StorageWriteException>()));
    expect(prefs.containsKey(_stays), isTrue);
  });

  // EN: Above 25 MB Android backs up nothing at all. The most stays and visits allowed,
  //     every text full, in letters that take three bytes each, must stay below it.
  // FR: Au-delà de 25 Mo, Android ne sauvegarde plus rien. Le plus de séjours et de
  //     visites permis, tous les textes pleins, en lettres de trois octets chacune, doit
  //     rester en dessous.
  test('the largest history fits in the Android backup', () async {
    String full(int length) => '日' * length;
    final crossing = CrossingInfo(
      timeMinutes: 1439,
      timeZone: full(InputLimits.maxTimeZoneLength),
      location: full(InputLimits.maxLocationLength),
      meansOfTravel: full(InputLimits.maxMeansOfTravelLength),
      carrier: full(InputLimits.maxCarrierLength),
    );
    await given({});
    final files = filesIn(folder());
    final s = await launch(files);
    await s.saveTrips([
      for (var i = 0; i < InputLimits.maxTrips; i++)
        Trip.create(
          arrivalDate: DateTime(2000, 1, 1 + i * 4),
          departureDate: DateTime(2000, 1, 4 + i * 4),
          status: TripStatus.actual,
          place: Place.elsewhere,
          placeName: full(InputLimits.maxPlaceNameLength),
          name: full(InputLimits.maxTripNameLength),
          label: full(InputLimits.maxStayLabelLength),
          journey: full(InputLimits.maxJourneyNameLength),
          notes: full(InputLimits.maxNotesLength),
          arrivalInfo: crossing,
          departureInfo: crossing,
        ),
    ]);
    await s.saveVisits([
      for (var i = 0; i < InputLimits.maxVisits; i++)
        DayVisit.create(date: DateTime(2000, 1, 1 + i), place: Place.canada),
    ]);
    final size = File(files.path).lengthSync();
    debugPrint('SIZE $size');
    expect(size, greaterThan(15 * 1000 * 1000), reason: 'the texts are full');
    expect(size, lessThan(25 * 1000 * 1000));
    expect((await launch(files)).loadTrips(), hasLength(InputLimits.maxTrips));
  });

  // EN: Records read at launch are reused; after a change the new ones must show.
  // FR: Les enregistrements lus au lancement sont réutilisés ; après un changement, les
  //     nouveaux doivent apparaître.
  test('a list read again after a change shows the change', () async {
    await given({
      _stays: _oldList([a, b]),
    });
    final files = filesIn(folder());
    for (final edit in ['first', 'second']) {
      final s = await launch(files);
      expect(ids(s), {a.id, b.id});
      await s.saveTrips([a.copyWith(notes: edit), b]);
      expect(s.loadTrips().map((t) => t.notes), [edit, null]);
      expect((await launch(files)).loadTrips().first.notes, edit);
    }
  });

  test('saves asked for together are kept in order', () async {
    await given({});
    final files = filesIn(folder());
    final s = await launch(files);
    await Future.wait([
      s.saveTrips([a]),
      s.saveTrips([a, b]),
      s.saveTrips([b]),
      s.saveTrips([b, c]),
      s.setHomeBaseJson(_home),
    ]);
    final next = await launch(files);
    expect(ids(next), {b.id, c.id});
    expect(next.homeBaseJson, _home);
  });
}

// EN: A device that loses a record between writing and reading back.
// FR: Un appareil qui perd un enregistrement entre l'écriture et la relecture.
class _LosingFiles extends RecordFiles {
  _LosingFiles(super.factory, super.folder);

  @override
  Future<RecordStore> reopen(RecordStore store) async {
    await store.database.rawDelete(
      'DELETE FROM stays WHERE rowid = (SELECT max(rowid) FROM stays)',
    );
    return super.reopen(store);
  }
}
