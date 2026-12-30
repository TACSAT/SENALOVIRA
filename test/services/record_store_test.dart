// EN: The records database on REAL SQLite files (sqflite_common_ffi): what is saved is
//     there after reopening, a failed or interrupted change leaves the last complete
//     state, a damaged or newer file is recognised without being touched, and deleted
//     text is really gone.
// FR: La base de données des enregistrements sur de VRAIS fichiers SQLite
//     (sqflite_common_ffi) : ce qui est enregistré est là après réouverture, un
//     changement échoué ou interrompu laisse le dernier état complet, un fichier abîmé
//     ou plus récent est reconnu sans être touché, et le texte supprimé est vraiment
//     parti.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snowbird_in_usa_tracker/services/record_store.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart'
    show StorageWriteException;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final factory = databaseFactoryFfi;
  late Directory dir;
  late String path;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('record-store');
    path = p.join(dir.path, 'records.db');
  });
  tearDown(() => dir.delete(recursive: true));

  Future<T> using<T>(Future<T> Function(RecordStore store) action) async {
    final store = await RecordStore.open(factory, path);
    try {
      return await action(store);
    } finally {
      await store.close();
    }
  }

  Future<RecordFileState> inspect() => RecordStore.inspect(factory, path);

  String record(String id, [String note = '']) =>
      jsonEncode({'id': id, 'notes': note});
  Map<String, String> records(Iterable<String> ids) => {
        for (final id in ids) id: record(id),
      };

  group('saving', () {
    test('everything is there after reopening, each list apart', () async {
      final text = {'a': record('a', "L'été à Québec 🍁 \"x\"\n';--")};
      await using((s) async {
        await s.save(RecordKind.stays, text);
        await s.save(RecordKind.visits, records(['v']));
        await s.saveSetting('home', '[1]');
        await s.saveState({'copy': 'verified'});
      });
      await using((s) async {
        expect(await s.read(RecordKind.stays), text.values);
        expect(await s.read(RecordKind.visits), [record('v')]);
        expect(await s.read(RecordKind.alerts), isEmpty);
        expect(await s.readSetting('home'), '[1]');
        expect(await s.readState('copy'), 'verified');
        expect(await s.readSetting('none'), isNull);
        await s.saveSetting('home', null);
        expect(await s.readSetting('home'), isNull);
      });
    });

    test('an edited record keeps its place; removed ones go', () async {
      await using((s) async {
        await s.save(RecordKind.stays, records(['a', 'b', 'c']));
        await s.save(RecordKind.stays, {
          'c': record('c'),
          'a': record('a', 'edited'),
          'd': record('d'),
        });
        expect(
          await s.read(RecordKind.stays),
          [record('a', 'edited'), record('c'), record('d')],
        );
      });
    });

    test('originals set aside are kept once, in the same step', () async {
      await using((s) async {
        for (var i = 0; i < 2; i++) {
          await s.save(RecordKind.stays, records(['a']), setAside: ['broken']);
        }
        expect(await s.readSetAside(RecordKind.stays), ['broken']);
        expect(await s.readSetAside(RecordKind.visits), isEmpty);
      });
    });

    test('a whole history is written in one step', () async {
      await using(
        (s) => s.saveAll(
          RecordContents()
            ..records[RecordKind.stays] = records(['a', 'b'])
            ..records[RecordKind.alerts] = records(['x'])
            ..setAside[RecordKind.visits] = {'bad'}
            ..settings['home'] = '[]'
            ..state['copy'] = 'copied',
        ),
      );
      await using((s) async {
        expect(await s.read(RecordKind.stays), hasLength(2));
        expect(await s.read(RecordKind.alerts), hasLength(1));
        expect(await s.readSetAside(RecordKind.visits), ['bad']);
        expect(await s.readSetting('home'), '[]');
        expect(await s.readState('copy'), 'copied');
      });
    });

    test('a deleted or edited text is not left in the file', () async {
      const deletedText = 'Clinique-Privee-Lausanne';
      Future<bool> inFile() async =>
          latin1.decode(await File(path).readAsBytes()).contains(deletedText);
      await using(
        (s) => s.save(RecordKind.stays, {
          for (var i = 0; i < 50; i++) '$i': record('$i', deletedText),
        }),
      );
      expect(await inFile(), isTrue);
      await using(
        (s) => s.save(RecordKind.stays, {
          for (var i = 0; i < 20; i++) '$i': record('$i'),
        }),
      );
      expect(await inFile(), isFalse);
    });

    test('at rest there is one file, no journal beside it', () async {
      await using((s) => s.save(RecordKind.stays, records(['a'])));
      expect(
        [for (final f in dir.listSync()) p.basename(f.path)],
        ['records.db'],
      );
    });

    test('2,000 full stays are saved and read quickly', () async {
      final many = {
        for (var i = 0; i < 2000; i++) '$i': record('$i', 'n' * 2000),
      };
      await using((s) async {
        final watch = Stopwatch()..start();
        await s.save(RecordKind.stays, many);
        await s.save(RecordKind.stays, {...many, '7': record('7', 'x')});
        expect(await s.read(RecordKind.stays), hasLength(2000));
        expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      });
      expect(await inspect(), RecordFileState.sound);
    });
  });

  group('failures', () {
    // EN: A trigger makes the device "refuse" one record in the middle of a change.
    // FR: Un déclencheur fait « refuser » un enregistrement par l'appareil au milieu
    //     d'un changement.
    test('a refused change leaves the last complete state', () async {
      await using((s) => s.save(RecordKind.stays, records(['a', 'b'])));
      final raw = await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await raw.execute(
        "CREATE TRIGGER refuse BEFORE INSERT ON stays WHEN NEW.id = 'bad' "
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
      );
      await raw.close();
      await using((s) async {
        await expectLater(
          s.save(
            RecordKind.stays,
            records(['b', 'c', 'bad', 'd']),
            setAside: ['x'],
          ),
          throwsA(isA<StorageWriteException>()),
        );
        await expectLater(
          s.saveAll(
            RecordContents()
              ..records[RecordKind.stays] = records(['bad'])
              ..records[RecordKind.visits] = records(['v'])
              ..state['copy'] = 'copied',
          ),
          throwsA(isA<StorageWriteException>()),
        );
        expect(await s.read(RecordKind.stays), [record('a'), record('b')]);
        expect(await s.read(RecordKind.visits), isEmpty);
        expect(await s.readSetAside(RecordKind.stays), isEmpty);
        expect(await s.readState('copy'), isNull);
        await s.save(RecordKind.stays, records(['c']));
        expect(await s.read(RecordKind.stays), [record('c')]);
      });
    });

    // EN: The files as a power cut, or a backup taken mid-write, would leave them:
    //     copied while a large change is half written.
    // FR: Les fichiers tels que les laisserait une coupure de courant, ou une
    //     sauvegarde faite en pleine écriture : copiés pendant qu'un gros changement
    //     est à moitié écrit.
    test('a change cut short returns to the last complete state', () async {
      final before = {
        for (var i = 0; i < 1500; i++) '$i': record('$i', 'old' * 700),
      };
      await using((s) => s.save(RecordKind.stays, before));
      final cut = p.join(dir.path, 'cut.db');
      final raw = await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await raw.rawQuery('PRAGMA cache_size = 10');
      await raw.transaction((txn) async {
        await txn.rawUpdate(
          "UPDATE stays SET data = replace(data, 'old', 'new')",
        );
        await File(path).copy(cut);
        await File('$path-journal').copy('$cut-journal');
      });
      await raw.close();
      expect(
        latin1.decode(await File(cut).readAsBytes()).contains('newnew'),
        isTrue,
        reason: 'the cut really is half written',
      );
      path = cut;
      expect(await inspect(), RecordFileState.sound);
      await using((s) async {
        expect(await s.read(RecordKind.stays), before.values);
      });
    });
  });

  group('looking at a file first', () {
    test('missing, empty and sound', () async {
      expect(await inspect(), RecordFileState.missing);
      await File(path).create();
      expect(await inspect(), RecordFileState.empty);
      await using((s) => s.save(RecordKind.stays, records(['a'])));
      expect(await inspect(), RecordFileState.sound);
      expect(
        [for (final f in dir.listSync()) p.basename(f.path)],
        ['records.db'],
        reason: 'the copy is removed',
      );
    });

    test('a newer file is recognised, refused and left as it was', () async {
      await using((s) => s.save(RecordKind.stays, records(['a'])));
      final raw = await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await raw.setVersion(RecordStore.schemaVersion + 1);
      await raw.close();
      final bytes = await File(path).readAsBytes();
      expect(await inspect(), RecordFileState.newer);
      await expectLater(RecordStore.open(factory, path), throwsA(anything));
      expect(await File(path).readAsBytes(), bytes);
    });

    test('damage of any kind is recognised, and the file is not touched',
        () async {
      await using(
        (s) => s.save(RecordKind.stays, {
          for (var i = 0; i < 400; i++) '$i': record('$i', 'note $i ' * 20),
        }),
      );
      final sound = await File(path).readAsBytes();
      final random = Random(7);
      final cases = {
        'not a database': utf8.encode('hello' * 500),
        'cut in half': sound.sublist(0, sound.length ~/ 2),
        'header lost': [...List.filled(100, 0), ...sound.skip(100)],
        'pages overwritten': [
          ...sound.take(4096),
          for (var i = 4096; i < sound.length; i++)
            i < 4096 * 6 ? random.nextInt(256) : sound[i],
        ],
      };
      for (final MapEntry(key: name, value: bytes) in cases.entries) {
        await File(path).writeAsBytes(bytes, flush: true);
        expect(await inspect(), RecordFileState.damaged, reason: name);
        expect(await File(path).readAsBytes(), bytes, reason: name);
      }
    });

    // EN: What Android leaves after silently replacing a damaged file: a valid
    //     database with nothing in it, although the file has content.
    // FR: Ce que laisse Android après avoir remplacé en silence un fichier abîmé : une
    //     base valide sans rien dedans, bien que le fichier ait du contenu.
    test('a file with content but no records tables counts as damage',
        () async {
      final raw = await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await raw.execute('CREATE TABLE android_metadata (locale TEXT)');
      await raw.close();
      expect(await inspect(), RecordFileState.damaged);
    });

    test('a table gone missing counts as damage', () async {
      await using((s) => s.save(RecordKind.stays, records(['a'])));
      final raw = await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await raw.execute('DROP TABLE visits');
      await raw.close();
      expect(await inspect(), RecordFileState.damaged);
    });
  });
}
