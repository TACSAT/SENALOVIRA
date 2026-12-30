// EN: The app's real storage on the device, in a new temporary folder each time, so a
//     test never meets the records of an earlier one.
// FR: Le vrai stockage de l'appli sur l'appareil, dans un nouveau dossier temporaire à
//     chaque fois ; un test ne rencontre donc jamais les données d'un précédent.

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snowbird_in_usa_tracker/services/record_files.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:sqflite/sqflite.dart';

Future<StorageService> openFreshStorage(SharedPreferences prefs) =>
    StorageService.open(prefs, freshFiles);

Future<RecordFiles> freshFiles() async {
  final parent = await getTemporaryDirectory();
  final folder = await parent.createTemp('records');
  return RecordFiles(databaseFactory, folder.path);
}
