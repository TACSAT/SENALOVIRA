// EN: Storage for the tests: the app's own code on real SQLite, in memory. Screen tests
//     run on a fake clock, where real files never answer, so only the files are
//     replaced. The same preferences mean the same phone: opening twice is a restart.
//     The files themselves are tested in test/services/.
// FR: Le stockage des tests : le code même de l'appli sur un vrai SQLite, en mémoire. Les
//     tests d'écran tournent sur une horloge simulée, où les vrais fichiers ne répondent
//     jamais ; seuls les fichiers sont donc remplacés. Les mêmes préférences sont le même
//     téléphone : ouvrir deux fois est un redémarrage. Les fichiers mêmes sont testés
//     dans test/services/.

import 'package:shared_preferences/shared_preferences.dart';
import 'package:snowbird_in_usa_tracker/services/record_files.dart';
import 'package:snowbird_in_usa_tracker/services/record_store.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _phones = Expando<MemoryRecordFiles>();

MemoryRecordFiles phoneOf(SharedPreferences prefs) =>
    _phones[prefs] ??= MemoryRecordFiles();

Future<StorageService> openStorage(SharedPreferences prefs) =>
    StorageService.open(prefs, () async => phoneOf(prefs));

class MemoryRecordFiles implements RecordFiles {
  RecordStore? store;

  // EN: The next launch finds the file damaged and replaced.
  // FR: Le prochain lancement trouve le fichier abîmé et remplacé.
  bool recovered = false;

  // EN: The device refuses every write, as when it is full.
  // FR: L'appareil refuse toute écriture, comme quand il est plein.
  Future<void> refuseWrites(bool refuse) =>
      store!.database.rawQuery('PRAGMA query_only = ${refuse ? 'ON' : 'OFF'}');

  @override
  Future<RecordOpening> openAtLaunch() async {
    store ??= await RecordStore.open(
      databaseFactoryFfiNoIsolate,
      inMemoryDatabasePath,
    );
    if (recovered) await store!.saveState({RecordFiles.lostState: '1'});
    return (store: store, newer: false, recovered: recovered);
  }

  @override
  Future<RecordStore> reopen(RecordStore store) async => store;
  @override
  Future<RecordFileState> inspect() async => RecordFileState.sound;
  @override
  Future<RecordFileState> refreshSpare() async => RecordFileState.sound;
  @override
  Future<void> forgetSpare() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('$invocation');
}
