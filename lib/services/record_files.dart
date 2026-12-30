// EN: Where the records file lives, and what happens to it when it is damaged
//     (DATABASE-DESIGN.md, "Damaged database files"). Three rules:
//       1. The real file is never opened before a copy of it has been checked.
//       2. A damaged file is moved aside untouched, never deleted.
//       3. The file that takes its place is finished first and then renamed into place,
//          so a power cut leaves the old situation or the new one, never half of one.
// FR: Où vit le fichier des enregistrements, et ce qui lui arrive quand il est abîmé
//     (DATABASE-DESIGN.md, « Damaged database files »). Trois règles :
//       1. Le vrai fichier n'est jamais ouvert avant qu'une copie ait été vérifiée.
//       2. Un fichier abîmé est mis de côté intact, jamais supprimé.
//       3. Le fichier qui le remplace est d'abord terminé, puis renommé à sa place : une
//          coupure de courant laisse l'ancienne situation ou la nouvelle, jamais une
//          moitié.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'package:snowbird_in_usa_tracker/services/record_store.dart';

// EN: What launch found. [store] is null when nothing may be written: the file comes
//     from a newer app ([newer]), or it cannot be checked or opened now.
// FR: Ce que le lancement a trouvé. [store] est null quand rien ne doit être écrit : le
//     fichier vient d'une appli plus récente ([newer]), ou il ne peut être ni vérifié ni
//     ouvert maintenant.
typedef RecordOpening = ({RecordStore? store, bool newer, bool recovered});

class RecordFiles {
  // EN: The folder left out of the phone's backup: the spare and damaged files only,
  //     never the records file itself. The name is also written in
  //     android/app/src/main/res/xml/ and ios/Runner/AppDelegate.swift
  //     (test/logic/identity_test.dart checks that they agree).
  // FR: Le dossier exclu de la sauvegarde du téléphone : le double et les fichiers
  //     abîmés seulement, jamais le fichier des enregistrements. Le nom figure aussi
  //     dans android/app/src/main/res/xml/ et ios/Runner/AppDelegate.swift
  //     (test/logic/identity_test.dart vérifie qu'ils concordent).
  static const localFolder = 'not-in-backup';
  static const fileName = 'records.db';

  // EN: State name: how many times a damaged file had to be replaced.
  // FR: Nom d'état : combien de fois un fichier abîmé a dû être remplacé.
  static const lostState = 'filesLost';

  final DatabaseFactory _factory;
  final String path;
  final String _local;

  RecordFiles(this._factory, String folder)
      : path = p.join(folder, fileName),
        _local = p.join(folder, localFolder);

  // EN: Android: the databases folder. iOS: Application Support, since sqflite's own
  //     default there is Documents, which is meant for files the user sees.
  // FR: Android : le dossier des bases de données. iOS : Application Support, car le
  //     choix par défaut de sqflite y est Documents, prévu pour les fichiers que voit
  //     l'utilisateur.
  static Future<RecordFiles> onThisPhone() async => RecordFiles(
        databaseFactory,
        defaultTargetPlatform == TargetPlatform.android
            ? await getDatabasesPath()
            : (await getApplicationSupportDirectory()).path,
      );

  // EN: Called around every step that changes a file, so a test can look at the folder
  //     as a power cut at that moment would leave it.
  // FR: Appelé autour de chaque étape qui change un fichier, pour qu'un test puisse voir
  //     le dossier tel que le laisserait une coupure de courant à cet instant.
  @visibleForTesting
  void Function()? onStep;

  String get spare => p.join(_local, 'spare.db');
  String get _check => p.join(_local, 'check.db');
  String get _next => p.join(_local, 'next.db');
  Directory get _aside => Directory(p.join(_local, 'damaged'));

  Future<RecordOpening> openAtLaunch() async {
    RecordFileState state;
    try {
      await Directory(_local).create(recursive: true);
      state = await inspect();
    } on FileSystemException {
      // EN: No room for a copy. Go on only if the file itself reads as sound; a file
      //     in doubt is left alone, and nothing is written.
      // FR: Pas de place pour une copie. Continuer seulement si le fichier même est
      //     lu comme sain ; un fichier douteux est laissé tel quel, et rien n'est
      //     écrit.
      state = await RecordStore.inspectInPlace(_factory, path);
      if (state != RecordFileState.sound && state != RecordFileState.newer) {
        return (store: null, newer: false, recovered: false);
      }
    }
    switch (state) {
      case RecordFileState.newer:
        return (store: null, newer: true, recovered: false);
      case RecordFileState.sound:
        return (store: await _open(), newer: false, recovered: false);
      case RecordFileState.damaged:
        await _moveAside(path);
        return (store: await _recover(), newer: false, recovered: true);
      case RecordFileState.missing:
      case RecordFileState.empty:
        // EN: A spare or a damaged file without a records file: the app stopped in the
        //     middle of a recovery. Finish it. Otherwise this is a first launch.
        // FR: Un double ou un fichier abîmé sans fichier d'enregistrements : l'appli
        //     s'est arrêtée au milieu d'une récupération. La terminer. Sinon, c'est un
        //     premier lancement.
        if (await File(spare).exists() || await _aside.exists()) {
          return (store: await _recover(), newer: false, recovered: true);
        }
        return (store: await _open(), newer: false, recovered: false);
    }
  }

  Future<RecordStore> _open() => RecordStore.open(_factory, path);

  // EN: Check the records file through a copy of it.
  // FR: Vérifier le fichier des enregistrements au moyen d'une copie.
  Future<RecordFileState> inspect() =>
      RecordStore.inspect(_factory, path, copyTo: _check);

  // EN: Close and open again, so what is read next comes from the file.
  // FR: Fermer et rouvrir, pour que la lecture suivante vienne du fichier.
  Future<RecordStore> reopen(RecordStore store) async {
    onStep?.call();
    await store.close();
    return _open();
  }

  // EN: Replace the spare with a checked copy of the file as it is now. The old spare
  //     stays until the new one is complete, and when the file turns out damaged.
  // FR: Remplacer le double par une copie vérifiée du fichier tel qu'il est. L'ancien
  //     double reste jusqu'à ce que le nouveau soit complet, et quand le fichier
  //     s'avère abîmé.
  Future<RecordFileState> refreshSpare() async {
    final state = await RecordStore.inspect(
      _factory,
      path,
      copyTo: _check,
      keepSound: true,
    );
    onStep?.call();
    if (state == RecordFileState.sound) await File(_check).rename(spare);
    onStep?.call();
    return state;
  }

  Future<void> forgetSpare() => RecordStore.discard(spare);

  // EN: The file was damaged while the app was open: write what is in memory to a new
  //     one, and move the damaged one aside.
  // FR: Le fichier s'est abîmé pendant que l'appli était ouverte : écrire ce qui est en
  //     mémoire dans un nouveau, et mettre l'abîmé de côté.
  Future<RecordStore> rebuild(RecordStore old, RecordContents contents) async {
    await RecordStore.discard(_next);
    final next = await RecordStore.open(_factory, _next);
    try {
      await next.saveAll(contents);
    } finally {
      await next.close();
    }
    try {
      await old.close();
    } catch (_) {
      // EN: A damaged file may refuse even this; it is moved aside all the same.
      // FR: Un fichier abîmé peut refuser même ceci ; il est mis de côté malgré tout.
    }
    onStep?.call();
    await _moveAside(path);
    onStep?.call();
    await File(_next).rename(path);
    onStep?.call();
    return _open();
  }

  // EN: Start again from the spare, or from nothing, and note in the new file itself
  //     that records may be missing: the warning then cannot be lost on the way.
  // FR: Repartir du double, ou de rien, et noter dans le nouveau fichier même que des
  //     données peuvent manquer : l'avertissement ne peut alors pas se perdre en
  //     chemin.
  Future<RecordStore> _recover() async {
    final state = await RecordStore.inspect(
      _factory,
      spare,
      copyTo: _next,
      keepSound: true,
    );
    onStep?.call();
    if (state == RecordFileState.damaged) await _moveAside(spare);
    onStep?.call();
    final next = await RecordStore.open(_factory, _next);
    try {
      final before = int.tryParse(await next.readState(lostState) ?? '') ?? 0;
      await next.saveState({lostState: '${before + 1}'});
    } finally {
      await next.close();
    }
    onStep?.call();
    await RecordStore.discard(path);
    onStep?.call();
    await File(_next).rename(path);
    onStep?.call();
    return _open();
  }

  Future<void> _moveAside(String damaged) async {
    await _aside.create(recursive: true);
    final name = '${DateTime.now().microsecondsSinceEpoch}.db';
    for (final suffix in ['', '-journal']) {
      final file = File('$damaged$suffix');
      if (await file.exists()) {
        onStep?.call();
        await file.rename(p.join(_aside.path, '$name$suffix'));
      }
    }
  }
}
