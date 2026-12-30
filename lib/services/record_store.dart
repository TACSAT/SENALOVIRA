// EN: The records database (DATABASE-DESIGN.md): stays, day visits, alerts, and the few
//     settings the user typed in, in one SQLite file. This class knows files, tables
//     and transactions, and nothing about what a stay is: each record is the same JSON
//     text as before, so the models still decide what is valid and a new field needs
//     no change of tables (MIG-5).
//
//     Every change is one transaction: it is saved completely or not at all, and once
//     the call returns it is on the device.
// FR: La base de données des enregistrements (DATABASE-DESIGN.md) : séjours, visites d'un
//     jour, alertes et les quelques réglages saisis par l'utilisateur, dans un seul
//     fichier SQLite. Cette classe connaît les fichiers, les tables et les
//     transactions, et rien de ce qu'est un séjour : chaque enregistrement est le même
//     texte JSON qu'avant ; les modèles décident donc toujours de ce qui est valide, et
//     un nouveau champ ne demande aucun changement de tables (MIG-5).
//
//     Chaque changement est une transaction : enregistré en entier ou pas du tout, et
//     une fois l'appel terminé, il est sur l'appareil.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'package:snowbird_in_usa_tracker/services/storage_service.dart'
    show StorageWriteException;

// EN: The three lists of records. The name is also the table's name.
// FR: Les trois listes d'enregistrements. Le nom est aussi celui de la table.
enum RecordKind { stays, visits, alerts }

// EN: What a database file turned out to be, before anything is written to it.
// FR: Ce qu'un fichier de base de données s'est révélé être, avant toute écriture.
enum RecordFileState {
  // EN: No file yet.
  // FR: Pas encore de fichier.
  missing,

  // EN: A file with nothing in it: never finished, or emptied by something else.
  // FR: Un fichier sans aucun contenu : jamais terminé, ou vidé par autre chose.
  empty,

  // EN: Complete and readable by this version.
  // FR: Complet et lisible par cette version.
  sound,

  // EN: Written by a newer app: never touch it (FR-12).
  // FR: Écrit par une appli plus récente : ne jamais y toucher (FR-12).
  newer,

  // EN: SQLite cannot read it, or its own check fails.
  // FR: SQLite ne peut pas le lire, ou sa propre vérification échoue.
  damaged,
}

// EN: Everything the file holds, in memory. What the app shows comes from here, and if
//     the file is damaged while the app is open, a new one is written from it.
// FR: Tout ce que contient le fichier, en mémoire. Ce que montre l'appli vient d'ici, et
//     si le fichier s'abîme pendant que l'appli est ouverte, un nouveau est écrit à
//     partir de ceci.
class RecordContents {
  final Map<RecordKind, Map<String, String>> records;
  final Map<RecordKind, Set<String>> setAside;
  final Map<String, String> settings;
  final Map<String, String> state;

  RecordContents()
      : records = {for (final kind in RecordKind.values) kind: {}},
        setAside = {for (final kind in RecordKind.values) kind: {}},
        settings = {},
        state = {};

  RecordContents.of(RecordContents other)
      : records = {
          for (final kind in RecordKind.values) kind: {...other.records[kind]!},
        },
        setAside = {
          for (final kind in RecordKind.values)
            kind: {...other.setAside[kind]!},
        },
        settings = {...other.settings},
        state = {...other.state};

  bool get hasRecords =>
      settings.isNotEmpty ||
      records.values.any((r) => r.isNotEmpty) ||
      setAside.values.any((r) => r.isNotEmpty);

  // EN: Whether everything the user entered is the same, text for text. [state] is the
  //     app's own bookkeeping and is left out.
  // FR: Si tout ce que l'utilisateur a saisi est identique, texte pour texte. [state]
  //     est la gestion interne de l'appli et n'est pas comparé.
  bool sameRecordsAs(RecordContents other) =>
      mapEquals(settings, other.settings) &&
      RecordKind.values.every(
        (kind) =>
            mapEquals(records[kind], other.records[kind]) &&
            setEquals(setAside[kind], other.setAside[kind]),
      );
}

class RecordStore {
  // EN: Version of the TABLES, kept in the file itself (user_version). The version of
  //     the records' own format stays in StorageService. Raise it only when an older
  //     app would misread or damage the file.
  // FR: Version des TABLES, gardée dans le fichier même (user_version). La version du
  //     format des enregistrements reste dans StorageService. À augmenter seulement si
  //     une ancienne appli lirait mal ou abîmerait le fichier.
  static const schemaVersion = 1;

  final Database _db;

  const RecordStore._(this._db);

  @visibleForTesting
  Database get database => _db;

  // EN: Look at the file without any risk to it. Android's standard handler DELETES a
  //     database file it finds damaged, and sqflite uses that handler when it opens a
  //     file for writing. So a copy is opened, never the file itself; if the copy is
  //     deleted, nothing is lost. The journal goes with it: after an interrupted write
  //     SQLite needs it to go back to the last complete state.
  // FR: Examiner le fichier sans aucun risque pour lui. Le gestionnaire standard
  //     d'Android SUPPRIME un fichier de base de données qu'il trouve abîmé, et sqflite
  //     utilise ce gestionnaire quand il ouvre un fichier en écriture. On ouvre donc
  //     une copie, jamais le fichier même ; si la copie est supprimée, rien n'est
  //     perdu. Le journal l'accompagne : après une écriture interrompue, SQLite en a
  //     besoin pour revenir au dernier état complet.
  //
  // EN: [copyTo] is where the copy goes. With [keepSound] a sound copy stays there: it
  //     is then a complete, checked spare.
  // FR: [copyTo] est l'emplacement de la copie. Avec [keepSound], une copie saine y
  //     reste : c'est alors un double complet et vérifié.
  static Future<RecordFileState> inspect(
    DatabaseFactory factory,
    String path, {
    String? copyTo,
    bool keepSound = false,
  }) async {
    if (!await File(path).exists()) return RecordFileState.missing;
    final copy = copyTo ?? '$path.check';
    await discard(copy);
    var keep = false;
    try {
      await File(path).copy(copy);
      final journal = File('$path-journal');
      if (await journal.exists()) await journal.copy('$copy-journal');
      final state = await _examine(factory, copy);
      keep = keepSound && state == RecordFileState.sound;
      // EN: Android does not report a badly damaged file: it deletes it, creates a
      //     blank one in its place and opens that without a word. A file that had
      //     content and now looks empty was therefore damaged. (Seen on Android 16;
      //     the SQLite on a computer or an iPhone reports an error instead.)
      // FR: Android ne signale pas un fichier très abîmé : il le supprime, en crée un
      //     vierge à sa place et l'ouvre sans un mot. Un fichier qui avait du contenu
      //     et semble maintenant vide était donc abîmé. (Constaté sur Android 16 ; le
      //     SQLite d'un ordinateur ou d'un iPhone signale plutôt une erreur.)
      return state == RecordFileState.empty && await File(path).length() > 0
          ? RecordFileState.damaged
          : state;
    } finally {
      if (!keep) await discard(copy);
    }
  }

  // EN: For a phone too full to hold a copy: look at the file itself, opened only for
  //     reading. Android's deleting handler is not used then. Less certain than
  //     [inspect], since an interrupted write cannot be undone this way.
  // FR: Pour un téléphone trop plein pour une copie : regarder le fichier même, ouvert
  //     en lecture seule. Le gestionnaire d'Android qui supprime n'est alors pas
  //     utilisé. Moins sûr qu'[inspect], car une écriture interrompue ne peut pas être
  //     annulée ainsi.
  static Future<RecordFileState> inspectInPlace(
    DatabaseFactory factory,
    String path,
  ) =>
      _examine(factory, path, readOnly: true);

  static Future<RecordFileState> _examine(
    DatabaseFactory factory,
    String copy, {
    bool readOnly = false,
  }) async {
    Database? db;
    try {
      // EN: No version given: sqflite then changes nothing in the file.
      // FR: Aucune version donnée : sqflite ne change alors rien dans le fichier.
      db = await factory.openDatabase(
        copy,
        options: OpenDatabaseOptions(singleInstance: false, readOnly: readOnly),
      );
      final version = await db.getVersion();
      if (version > schemaVersion) return RecordFileState.newer;
      final check = await db.rawQuery('PRAGMA integrity_check');
      if (check.length != 1 || check.single.values.single != 'ok') {
        return RecordFileState.damaged;
      }
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final names = {for (final row in tables) row['name']};
      if (version == 0 && !names.any(_tables.contains)) {
        return RecordFileState.empty;
      }
      return names.containsAll(_tables)
          ? RecordFileState.sound
          : RecordFileState.damaged;
    } on DatabaseException {
      return RecordFileState.damaged;
    } finally {
      try {
        await db?.close();
      } on DatabaseException {
        // EN: Closing a damaged copy may fail; it is deleted anyway.
        // FR: Fermer une copie abîmée peut échouer ; elle est supprimée de toute
        //     façon.
      }
    }
  }

  // EN: Delete a file of ours with everything SQLite may have put beside it.
  // FR: Supprimer un de nos fichiers avec tout ce que SQLite a pu mettre à côté.
  static Future<void> discard(String path) async {
    for (final suffix in ['', '-journal', '-wal', '-shm']) {
      final file = File('$path$suffix');
      if (await file.exists()) await file.delete();
    }
  }

  // EN: Open the file for use, creating it if it does not exist. Call [inspect] first,
  //     and never this on a damaged file.
  // FR: Ouvrir le fichier pour l'utiliser, en le créant s'il n'existe pas. Appeler
  //     [inspect] d'abord, et jamais ceci sur un fichier abîmé.
  static Future<RecordStore> open(DatabaseFactory factory, String path) async {
    final db = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        singleInstance: false,
        onConfigure: _configure,
        onCreate: (db, _) async {
          for (final statement in _schema) {
            await db.execute(statement);
          }
        },
        // EN: Without this, sqflite would lower the version of a newer file.
        // FR: Sans ceci, sqflite abaisserait la version d'un fichier plus récent.
        onDowngrade: (_, from, to) =>
            throw StateError('Records file version $from is newer than $to.'),
      ),
    );
    return RecordStore._(db);
  }

  // EN: One file at rest, not a write-ahead log beside it that a phone backup could
  //     separate from it; every commit reaches the device before the call returns; and
  //     deleted text is overwritten, not left in free space. The pragmas that answer
  //     with a row go through rawQuery: Android refuses them in execute.
  // FR: Un seul fichier au repos, sans journal d'écriture anticipée à côté qu'une
  //     sauvegarde du téléphone pourrait en séparer ; chaque validation atteint
  //     l'appareil avant la fin de l'appel ; et le texte supprimé est écrasé, pas
  //     laissé dans l'espace libre. Les pragmas qui répondent par une ligne passent par
  //     rawQuery : Android les refuse dans execute.
  static Future<void> _configure(Database db) async {
    await db.rawQuery('PRAGMA journal_mode = DELETE');
    await db.rawQuery('PRAGMA secure_delete = ON');
    await db.execute('PRAGMA synchronous = FULL');
  }

  static const _tables = {
    'stays',
    'visits',
    'alerts',
    'settings',
    'set_aside',
    'state',
  };

  static const _schema = [
    'CREATE TABLE stays (id TEXT NOT NULL UNIQUE, data TEXT NOT NULL)',
    'CREATE TABLE visits (id TEXT NOT NULL UNIQUE, data TEXT NOT NULL)',
    'CREATE TABLE alerts (id TEXT NOT NULL UNIQUE, data TEXT NOT NULL)',
    'CREATE TABLE settings (name TEXT NOT NULL UNIQUE, data TEXT NOT NULL)',
    'CREATE TABLE set_aside (kind TEXT NOT NULL, data TEXT NOT NULL, '
        'UNIQUE (kind, data))',
    'CREATE TABLE state (name TEXT NOT NULL UNIQUE, value TEXT NOT NULL)',
  ];

  // EN: The JSON text of every record, in the order they were first saved.
  // FR: Le texte JSON de chaque enregistrement, dans l'ordre du premier
  //     enregistrement.
  Future<List<String>> read(RecordKind kind) async {
    final rows =
        await _db.query(kind.name, columns: ['data'], orderBy: 'rowid');
    return [for (final row in rows) row['data']! as String];
  }

  // EN: Make the list exactly [records] (id to JSON text), touching only what changed.
  //     [setAside] holds originals that could not be read: they are kept in the same
  //     step, so a damaged original can never be lost between the two.
  // FR: Rendre la liste exactement égale à [records] (id vers texte JSON), en ne touchant
  //     que ce qui a changé. [setAside] contient des originaux illisibles : ils sont
  //     gardés dans la même étape ; un original abîmé ne peut donc jamais se perdre
  //     entre les deux.
  Future<void> save(
    RecordKind kind,
    Map<String, String> records, {
    Iterable<String> setAside = const [],
  }) =>
      _write((txn) => _replace(txn, kind, records, setAside));

  // EN: Write a whole history in ONE step, for the first copy from the old storage and
  //     for a new file after damage: either all of it is there or none of it.
  // FR: Écrire tout un historique en UNE étape, pour la première copie depuis l'ancien
  //     stockage et pour un nouveau fichier après un dommage : tout y est, ou rien.
  Future<void> saveAll(RecordContents contents) => _write((txn) async {
        for (final kind in RecordKind.values) {
          await _replace(
            txn,
            kind,
            contents.records[kind]!,
            contents.setAside[kind]!,
          );
        }
        for (final MapEntry(:key, :value) in contents.settings.entries) {
          await _put(txn, 'settings', 'data', key, value);
        }
        for (final MapEntry(:key, :value) in contents.state.entries) {
          await _put(txn, 'state', 'value', key, value);
        }
      });

  // EN: Read the whole file.
  // FR: Lire tout le fichier.
  Future<RecordContents> readAll() async {
    final all = RecordContents();
    for (final kind in RecordKind.values) {
      for (final row in await _db.query(kind.name, orderBy: 'rowid')) {
        all.records[kind]![row['id']! as String] = row['data']! as String;
      }
      all.setAside[kind]!.addAll(await readSetAside(kind));
    }
    for (final row in await _db.query('settings')) {
      all.settings[row['name']! as String] = row['data']! as String;
    }
    for (final row in await _db.query('state')) {
      all.state[row['name']! as String] = row['value']! as String;
    }
    return all;
  }

  // EN: SQLite's own check of the open file.
  // FR: La vérification du fichier ouvert par SQLite même.
  Future<bool> isSound() async {
    final check = await _db.rawQuery('PRAGMA integrity_check');
    return check.length == 1 && check.single.values.single == 'ok';
  }

  Future<List<String>> readSetAside(RecordKind kind) async {
    final rows = await _db.query(
      'set_aside',
      columns: ['data'],
      where: 'kind = ?',
      whereArgs: [kind.name],
      orderBy: 'rowid',
    );
    return [for (final row in rows) row['data']! as String];
  }

  Future<String?> readSetting(String name) => _get('settings', 'data', name);

  // EN: Null removes the setting.
  // FR: Null retire le réglage.
  Future<void> saveSetting(String name, String? data) =>
      _write((txn) => _put(txn, 'settings', 'data', name, data));

  Future<String?> readState(String name) => _get('state', 'value', name);

  // EN: All of [values] in one step.
  // FR: Toutes les [values] en une étape.
  Future<void> saveState(Map<String, String> values) => _write((txn) async {
        for (final MapEntry(:key, :value) in values.entries) {
          await _put(txn, 'state', 'value', key, value);
        }
      });

  Future<void> close() => _db.close();

  static Future<void> _replace(
    Transaction txn,
    RecordKind kind,
    Map<String, String> records,
    Iterable<String> setAside,
  ) async {
    final rows = await txn.query(kind.name, columns: ['id', 'data']);
    final stored = {
      for (final row in rows) row['id']! as String: row['data']! as String,
    };
    final batch = txn.batch();
    for (final original in setAside) {
      batch.insert(
        'set_aside',
        {'kind': kind.name, 'data': original},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    for (final id in stored.keys) {
      if (!records.containsKey(id)) {
        batch.delete(kind.name, where: 'id = ?', whereArgs: [id]);
      }
    }
    for (final MapEntry(key: id, value: data) in records.entries) {
      final before = stored[id];
      if (before == null) {
        batch.insert(kind.name, {'id': id, 'data': data});
      } else if (before != data) {
        // EN: UPDATE, not REPLACE: the record keeps its place in the list.
        // FR: UPDATE, pas REPLACE : l'enregistrement garde sa place dans la liste.
        batch.update(
          kind.name,
          {'data': data},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    }
    await batch.commit(noResult: true);
  }

  Future<String?> _get(String table, String column, String name) async {
    final rows = await _db.query(
      table,
      columns: [column],
      where: 'name = ?',
      whereArgs: [name],
    );
    return rows.isEmpty ? null : rows.single[column]! as String;
  }

  static Future<void> _put(
    Transaction txn,
    String table,
    String column,
    String name,
    String? value,
  ) =>
      value == null
          ? txn.delete(table, where: 'name = ?', whereArgs: [name])
          : txn.insert(
              table,
              {'name': name, column: value},
              conflictAlgorithm: ConflictAlgorithm.replace,
            );

  // EN: Any failure undoes the whole step and becomes the one exception the screens
  //     already know how to report.
  // FR: Tout échec annule l'étape entière et devient la seule exception que les écrans
  //     savent déjà signaler.
  Future<void> _write(Future<void> Function(Transaction txn) action) async {
    try {
      await _db.transaction(action);
    } on DatabaseException {
      throw const StorageWriteException();
    }
  }
}
