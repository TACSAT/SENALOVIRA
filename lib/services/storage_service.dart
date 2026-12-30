// EN: The single gateway between runtime state and on-device persistent storage.
//     ALL reads and writes go through this class — no widget, repository, or other
//     service touches the database or SharedPreferences directly. Records, home
//     periods and tracked places live in the records database (RecordStore); small
//     preferences stay in SharedPreferences. This hard boundary means:
//       • The storage format can change without hunting down scattered accesses.
//       • Business logic is never mixed with serialisation detail.
//       • The service can be replaced with a stub in unit tests without a real device.
//     This class contains NO business logic — it only serialises, deserialises,
//     and delegates validation errors upward to the caller.
//
// FR: Unique passerelle entre l'état en mémoire et le stockage persistant sur
//     l'appareil. TOUTES les lectures et écritures passent par cette classe —
//     aucun widget, dépôt ou autre service n'accède directement à la base ni à
//     SharedPreferences. Les enregistrements, périodes de domicile et lieux suivis
//     vivent dans la base (RecordStore) ; les petites préférences restent dans
//     SharedPreferences.
//     Cette frontière stricte signifie :
//       • Le format de stockage peut changer sans trouver tous les accès dispersés.
//       • La logique métier n'est jamais mélangée aux détails de sérialisation.
//       • Le service peut être remplacé par un stub dans les tests unitaires.
//     Cette classe ne contient AUCUNE logique métier — elle sérialise,
//     désérialise et remonte les erreurs de validation à l'appelant.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snowbird_in_usa_tracker/models/day_alert.dart';
import 'package:snowbird_in_usa_tracker/models/day_visit.dart';
import 'package:snowbird_in_usa_tracker/models/trip.dart';
import 'package:snowbird_in_usa_tracker/services/old_records.dart';
import 'package:snowbird_in_usa_tracker/services/record_files.dart';
import 'package:snowbird_in_usa_tracker/services/record_store.dart';

// EN: What went wrong, if anything, while loading. Surfaced to the user because
//     showing an empty history without explanation would look like data loss.
// FR: Ce qui a mal tourné, le cas échéant, au chargement. Montré à l'utilisateur
//     car un historique vide sans explication ressemblerait à une perte de données.
//     [recovered]: the file itself was damaged and an earlier copy, or an empty file,
//     took its place.
//     [recovered] : le fichier même était abîmé, et une copie antérieure, ou un fichier
//     vide, a pris sa place.
enum StorageLoadProblem { none, unreadable, recovered, newerVersion }

// EN: The device did not accept a write. Callers must tell the user and must not
//     present the change as saved.
// FR: L'appareil n'a pas accepté une écriture. L'appelant doit en aviser
//     l'utilisateur et ne pas présenter le changement comme enregistré.
class StorageWriteException implements Exception {
  const StorageWriteException();
}

class StorageService {
  // EN: Version of the records' own format (FR-12), kept in the database beside them.
  //     1 to 3 are described in OldRecords; 3 is also the database's first. Raise this
  //     whenever an older app would misread new data: it then refuses to write. An
  //     older build cannot count version 3 correctly (it would add a Canadian stay to
  //     United States days); release notes must say so.
  // FR: Version du format des enregistrements (FR-12), gardée dans la base à côté d'eux.
  //     Les versions 1 à 3 sont décrites dans OldRecords ; 3 est aussi la première de
  //     la base. Augmenter dès qu'une ancienne appli lirait mal les nouvelles données :
  //     elle refuse alors d'écrire. Une version plus ancienne ne peut pas compter
  //     correctement la version 3 (elle ajouterait un séjour au Canada aux jours aux
  //     États-Unis) ; les notes de version doivent le dire.
  static const schemaVersion = 3;

  // EN: Names in the database's state table. Never rename them.
  // FR: Noms dans la table d'état de la base. Ne jamais les renommer.
  static const _sFormat = 'format';
  static const _sCopy = 'copy';
  static const _copied = 'copied';
  static const _verified = 'verified';
  static const _sOlderStays = 'olderStays';
  static const _sChecked = 'missingChecked';
  static const _sLostChecked = 'filesLostChecked';

  // EN: One-shot onboarding flags. The disclaimer (FR-14) and the single
  //     backup reminder (FR-11) must each be shown exactly once; these booleans
  //     record that they have been acknowledged so they never nag again.
  // FR: Indicateurs d'accueil à usage unique. L'avertissement (FR-14) et l'unique
  //     rappel de sauvegarde (FR-11) doivent chacun être montrés exactement une
  //     fois ; ces booléens consignent leur acquittement pour qu'ils ne
  //     reviennent jamais importuner.
  static const _kDisclaimerAckKey = 'snowbird.flags.disclaimerAck.v1';
  static const _kBackupReminderKey = 'snowbird.flags.backupReminderShown.v1';

  // EN: User preference keys (FR-20). Locale is stored as a language code
  //     ('en'/'fr'/'es') or ABSENT to mean "follow the phone"; theme as a ThemeMode
  //     name; text scale as a multiplier applied on top of the OS setting.
  // FR: Clés de préférences utilisateur (FR-20). La locale est stockée comme code
  //     de langue (« en »/« fr »/« es ») ou ABSENTE pour « suivre le téléphone » ; le
  //     thème comme nom de ThemeMode ; l'échelle du texte comme multiplicateur
  //     appliqué par-dessus le réglage de l'OS.
  static const _kLocaleKey = 'snowbird.settings.locale.v1';
  static const _kThemeModeKey = 'snowbird.settings.themeMode.v1';
  static const _kTextScaleKey = 'snowbird.settings.textScale.v1';
  static const _kHighContrastKey = 'snowbird.settings.highContrast.v1';
  // EN: Whether the optional app lock is on (WRK-11). Only the switch is
  //     stored: no biometric data ever reaches the app.
  // FR: Si le verrouillage facultatif est activé (WRK-11). Seul l'interrupteur
  //     est enregistré : aucune donnée biométrique n'atteint jamais l'appli.
  // EN: Also read by SceneDelegate.swift and MainActivity.kt: change them together.
  // FR: Aussi lue par SceneDelegate.swift et MainActivity.kt : les changer ensemble.
  static const _kAppLockKey = 'snowbird.settings.appLock.v1';
  static const _kHideReminderDetailsKey =
      'snowbird.settings.hideReminderDetails.v1';
  // EN: Which places are unfolded in the days present table (section 6). A lost value
  //     only folds them again.
  // FR: Quels lieux sont dépliés dans le tableau des jours de présence (section 6). Une
  //     valeur perdue ne fait que les replier.
  static const _kExpandedPlacesKey = 'snowbird.places.expanded.v1';
  static const _kPlacesNoteKey = 'snowbird.flags.placesNoteShown.v1';
  // EN: Whether days worked are recorded (WRK-1: off by default).
  // FR: Si les jours travaillés sont notés (WRK-1 : désactivé par défaut).
  static const _kWorkEnabledKey = 'snowbird.settings.workEnabled.v1';

  // EN: Whether the stay list is grouped by journey (STY-11). Remembered,
  //     unlike the list filter: grouping hides no stay, it only orders them.
  // FR: Si la liste des séjours est groupée par voyage (STY-11). Mémorisé,
  //     contrairement au filtre de la liste : grouper ne cache aucun séjour,
  //     il ne fait que les ordonner.
  static const _kListByJourneyKey = 'snowbird.settings.listByJourney.v1';

  final SharedPreferences _prefs;
  final RecordFiles? _files;
  RecordStore? _store;

  // EN: What the app shows. Changed only after the device accepted the write.
  // FR: Ce que montre l'appli. Ne change qu'après l'écriture acceptée par l'appareil.
  RecordContents _contents;

  // EN: The records already read at launch, by id. Reading a date is slow on Apple
  //     devices, so launch does it once; a change to a list empties its part.
  // FR: Les enregistrements déjà lus au lancement, par id. Lire une date est lent sur les
  //     appareils Apple ; le lancement ne le fait donc qu'une fois. Un changement à une
  //     liste vide sa partie.
  final Map<RecordKind, Map<String, Object>> _parsed;

  // EN: Lists that only a newer app can read.
  // FR: Listes que seule une appli plus récente peut lire.
  final Set<RecordKind> _newer;

  // EN: The records file could not be opened: what is missing is unknown.
  // FR: Le fichier des enregistrements n'a pas pu être ouvert : on ignore ce qui manque.
  final bool _unavailable;

  // EN: Worst problem met at this launch.
  // FR: Pire problème rencontré à ce lancement.
  final StorageLoadProblem loadProblem;

  StorageService._(
    this._prefs,
    this._files,
    this._store,
    this._contents,
    this.loadProblem, {
    Map<RecordKind, Map<String, Object>>? parsed,
    Set<RecordKind> newer = const {},
    bool unavailable = false,
  })  : _parsed = parsed ?? {},
        _newer = newer,
        _unavailable = unavailable;

  // EN: Open the records at launch, copying them from the settings file the first time
  //     (DATABASE-DESIGN.md, "Copying the old records"). Never throws: whatever goes
  //     wrong, the app opens, shows what can be read, and refuses changes rather than
  //     risk what is stored.
  // FR: Ouvrir les enregistrements au lancement, en les copiant du fichier de réglages la
  //     première fois (DATABASE-DESIGN.md, « Copying the old records »). Ne lance jamais
  //     d'exception : quoi qu'il arrive, l'appli s'ouvre, montre ce qui est lisible, et
  //     refuse les changements plutôt que de risquer ce qui est enregistré.
  static Future<StorageService> open(
    SharedPreferences prefs, [
    Future<RecordFiles> Function() locate = RecordFiles.onThisPhone,
  ]) async {
    // EN: Read only if it turns out to be needed: once the copy is verified, never.
    // FR: Lu seulement si c'est nécessaire : une fois la copie vérifiée, jamais.
    late final old = OldRecords.read(prefs);
    RecordFiles files;
    RecordOpening opening;
    RecordContents contents;
    try {
      files = await locate();
      opening = await files.openAtLaunch();
      contents = await opening.store?.readAll() ?? RecordContents();
    } catch (_) {
      return _withoutFile(prefs, old);
    }

    final store = opening.store;
    final format = int.tryParse(contents.state[_sFormat] ?? '') ?? 0;
    if (opening.newer || format > schemaVersion) {
      try {
        await store?.close();
      } catch (_) {}
      return StorageService._(
        prefs,
        files,
        null,
        RecordContents(),
        StorageLoadProblem.newerVersion,
        newer: {...RecordKind.values},
      );
    }
    if (store == null) return _withoutFile(prefs, old);

    // EN: "Verified" is written once the copy has been read back. Records without it and
    //     without an old copy to compare with are complete too, since the copy is one
    //     step: they are then the only ones there are.
    // FR: « Vérifié » est écrit une fois la copie relue. Des enregistrements sans cette
    //     marque et sans ancienne copie à comparer sont complets aussi, puisque la copie
    //     se fait en une étape : ce sont alors les seuls qui existent.
    if (contents.state[_sCopy] != _verified &&
        !(contents.hasRecords &&
            !old.contents.hasRecords &&
            old.newer.isEmpty)) {
      return _copy(prefs, files, store, old, recovered: opening.recovered);
    }

    // EN: A later launch, and the file opened cleanly: the old copy can go.
    // FR: Un lancement ultérieur, et le fichier s'est ouvert sans problème : l'ancienne
    //     copie peut partir.
    if (!opening.recovered && contents.state[_sCopy] == _verified) {
      await OldRecords.forget(prefs);
    }

    final parsed = <RecordKind, Map<String, Object>>{};
    final bad = _unreadable(contents, parsed);
    final service = StorageService._(
      prefs,
      files,
      store,
      contents,
      opening.recovered
          ? StorageLoadProblem.recovered
          : bad.isEmpty
              ? StorageLoadProblem.none
              : StorageLoadProblem.unreadable,
      parsed: parsed,
    );
    await service._setAside(bad);
    await service._refreshSpare();
    return service;
  }

  // EN: The first launch with the database. If anything fails, the old records are
  //     shown, changes are refused, and the next launch makes the copy again.
  // FR: Le premier lancement avec la base. Si quoi que ce soit échoue, les anciens
  //     enregistrements sont montrés, les changements refusés, et le lancement suivant
  //     refait la copie.
  static Future<StorageService> _copy(
    SharedPreferences prefs,
    RecordFiles files,
    RecordStore store,
    OldRecords old, {
    required bool recovered,
  }) async {
    final problem = old.newer.isNotEmpty
        ? StorageLoadProblem.newerVersion
        : recovered
            ? StorageLoadProblem.recovered
            : old.damaged.isNotEmpty
                ? StorageLoadProblem.unreadable
                : StorageLoadProblem.none;
    final wanted = RecordContents.of(old.contents);
    wanted.state.addAll({
      _sFormat: '$schemaVersion',
      _sCopy: _copied,
      _sChecked: '${old.checked}',
      if (old.hadOlderStays) _sOlderStays: '1',
    });

    var open = store;
    if (old.newer.isEmpty) {
      try {
        await open.saveAll(wanted);
        open = await files.reopen(open);
        final written = await open.readAll();
        if (written.sameRecordsAs(wanted) && await open.isSound()) {
          await open.saveState({_sCopy: _verified});
          written.state[_sCopy] = _verified;
          final service = StorageService._(
            prefs,
            files,
            open,
            written,
            problem,
            parsed: old.parsed,
          );
          await service._refreshSpare();
          return service;
        }
      } catch (_) {
        // EN: Falls through to the old records, below.
        // FR: Continue vers les anciens enregistrements, ci-dessous.
      }
    }
    try {
      await open.close();
    } catch (_) {}
    return StorageService._(
      prefs,
      files,
      null,
      wanted,
      problem,
      parsed: old.parsed,
      newer: old.newer,
    );
  }

  static StorageService _withoutFile(
    SharedPreferences prefs,
    OldRecords old,
  ) =>
      StorageService._(
        prefs,
        null,
        null,
        old.contents,
        old.newer.isEmpty
            ? StorageLoadProblem.unreadable
            : StorageLoadProblem.newerVersion,
        parsed: old.parsed,
        newer: old.newer,
        unavailable: true,
      );

  // EN: Whether stays or day visits are missing from what the app shows, NOW. Unlike
  //     [loadProblem], which describes this launch, it lasts through a save and a
  //     restart, until the user has checked. Damaged alerts do not count: no total
  //     depends on them.
  // FR: Si des séjours ou des visites d'un jour manquent à ce que montre l'appli, EN CE
  //     MOMENT. Contrairement à [loadProblem], qui décrit ce lancement, il dure après un
  //     enregistrement et un redémarrage, jusqu'à ce que l'utilisateur ait vérifié. Les
  //     alertes abîmées ne comptent pas : aucun total n'en dépend.
  StorageLoadProblem get recordsProblem {
    if (_newer.contains(RecordKind.stays) ||
        _newer.contains(RecordKind.visits)) {
      return StorageLoadProblem.newerVersion;
    }
    if (_filesLost > _number(_sLostChecked)) {
      return StorageLoadProblem.recovered;
    }
    if (_unavailable || _missing > _number(_sChecked)) {
      return StorageLoadProblem.unreadable;
    }
    return StorageLoadProblem.none;
  }

  int _number(String state) => int.tryParse(_contents.state[state] ?? '') ?? 0;
  int get _filesLost => _number(RecordFiles.lostState);
  int get _missing =>
      _contents.setAside[RecordKind.stays]!.length +
      _contents.setAside[RecordKind.visits]!.length;

  // EN: The user has checked their records. The originals set aside are kept.
  // FR: L'utilisateur a vérifié ses données. Les originaux mis de côté sont gardés.
  Future<void> setMissingRecordsChecked() => _change((next) {
        next.state[_sChecked] = '$_missing';
        next.state[_sLostChecked] = '$_filesLost';
        return (store) => store.saveState({
              _sChecked: next.state[_sChecked]!,
              _sLostChecked: next.state[_sLostChecked]!,
            });
      });

  // EN: True when the stays were copied from a version before places existed, for the
  //     one-time "what is new" note (MIG-4).
  // FR: Vrai quand les séjours viennent d'une version antérieure aux lieux, pour la note
  //     unique « quoi de neuf » (MIG-4).
  bool get loadedOlderTrips => _contents.state[_sOlderStays] != null;

  List<Trip> loadTrips() => _load(RecordKind.stays, Trip.fromJson);

  // EN: Persist the full trip list, replacing what was stored. Throws
  //     StorageWriteException if the device refuses, so a failure is never silent.
  // FR: Persister la liste complète des séjours, en remplaçant l'ancienne. Lance
  //     StorageWriteException si l'appareil refuse : un échec n'est jamais muet.
  Future<void> saveTrips(List<Trip> trips) => _save(
        RecordKind.stays,
        {for (final t in trips) t.id: jsonEncode(t.toJson())},
      );

  List<DayAlert> loadAlerts() => _load(RecordKind.alerts, DayAlert.fromJson);

  Future<void> saveAlerts(List<DayAlert> alerts) => _save(
        RecordKind.alerts,
        {for (final a in alerts) a.id: jsonEncode(a.toJson())},
      );

  List<DayVisit> loadVisits() => _load(RecordKind.visits, DayVisit.fromJson);

  Future<void> saveVisits(List<DayVisit> visits) => _save(
        RecordKind.visits,
        {for (final v in visits) v.id: jsonEncode(v.toJson())},
      );

  // EN: Synchronous, from memory: unreadable rows were taken out at launch.
  // FR: Synchrone, depuis la mémoire : les lignes illisibles ont été retirées au
  //     lancement.
  List<T> _load<T>(
    RecordKind kind,
    T Function(Map<String, dynamic>) parse,
  ) =>
      [
        for (final MapEntry(key: id, value: text)
            in _contents.records[kind]!.entries)
          _parsed[kind]?[id] as T? ??
              parse(jsonDecode(text) as Map<String, dynamic>),
      ];

  // EN: Take out of [contents], and return, every row that is not a valid record of its
  //     own id. One bad row never hides the others. The good ones go into [parsed].
  // FR: Retirer de [contents], et renvoyer, chaque ligne qui n'est pas un enregistrement
  //     valide portant son propre id. Une mauvaise ligne ne cache jamais les autres. Les
  //     bonnes vont dans [parsed].
  static Map<RecordKind, List<String>> _unreadable(
    RecordContents contents,
    Map<RecordKind, Map<String, Object>> parsed,
  ) {
    final bad = <RecordKind, List<String>>{};
    for (final kind in RecordKind.values) {
      contents.records[kind]!.removeWhere((id, text) {
        try {
          final json = jsonDecode(text) as Map<String, dynamic>;
          final Object record;
          final String found;
          switch (kind) {
            case RecordKind.stays:
              final stay = Trip.fromJson(json);
              (record, found) = (stay, stay.id);
            case RecordKind.visits:
              final visit = DayVisit.fromJson(json);
              (record, found) = (visit, visit.id);
            case RecordKind.alerts:
              final alert = DayAlert.fromJson(json);
              (record, found) = (alert, alert.id);
          }
          if (found == id) {
            (parsed[kind] ??= {})[id] = record;
            return false;
          }
        } catch (_) {
          // EN: Unreadable: set aside like a wrong id.
          // FR: Illisible : mis de côté comme un mauvais id.
        }
        (bad[kind] ??= []).add(text);
        return true;
      });
    }
    return bad;
  }

  // EN: Keep unreadable originals in memory at once, so the warning shows and the next
  //     save carries them. If the device refuses now, they are still in their rows.
  // FR: Garder tout de suite les originaux illisibles en mémoire : l'avertissement
  //     s'affiche et le prochain enregistrement les emporte. Si l'appareil refuse
  //     maintenant, ils sont encore dans leurs lignes.
  Future<void> _setAside(Map<RecordKind, List<String>> bad) async {
    for (final MapEntry(key: kind, value: texts) in bad.entries) {
      _contents.setAside[kind]!.addAll(texts);
      try {
        await _save(kind, _contents.records[kind]!);
      } on StorageWriteException {
        // EN: Tried again with the next save, or at the next launch.
        // FR: Réessayé au prochain enregistrement, ou au prochain lancement.
      }
    }
  }

  Future<void> _save(RecordKind kind, Map<String, String> records) =>
      _change((next) {
        next.records[kind] = records;
        return (store) =>
            store.save(kind, records, setAside: next.setAside[kind]!);
      });

  Future<void> _saveSetting(String name, String? data) => _change((next) {
        data == null ? next.settings.remove(name) : next.settings[name] = data;
        return (store) => store.saveSetting(name, data);
      });

  // EN: Every change goes through here, one at a time: the spare is a copy of the file,
  //     and must not be taken while another change is being written.
  // FR: Chaque changement passe par ici, un à la fois : le double est une copie du
  //     fichier, et ne doit pas être fait pendant l'écriture d'un autre changement.
  Future<void> _tail = Future<void>.value();

  Future<void> _change(
    Future<void> Function(RecordStore) Function(RecordContents next) prepare,
  ) {
    final result = _tail.then((_) => _apply(prepare));
    _tail = result.catchError((Object _) {});
    return result;
  }

  Future<void> _apply(
    Future<void> Function(RecordStore) Function(RecordContents next) prepare,
  ) async {
    final store = _store;
    if (store == null) throw const StorageWriteException();
    final before = _contents;
    final next = RecordContents.of(before);
    final write = prepare(next);
    try {
      await write(store);
    } on StorageWriteException {
      if (!await _rebuildIfDamaged(next)) rethrow;
    }
    for (final kind in RecordKind.values) {
      if (!identical(before.records[kind], next.records[kind]) &&
          !mapEquals(before.records[kind], next.records[kind])) {
        _parsed.remove(kind);
      }
    }
    _contents = next;
    if (_removesText(before, next)) await _refreshSpare(removed: true);
  }

  // EN: Whether something the user deleted or replaced would live on in the spare.
  // FR: Si quelque chose que l'utilisateur a supprimé ou remplacé survivrait dans le
  //     double.
  static bool _removesText(RecordContents before, RecordContents next) {
    bool gone(Map<String, String> a, Map<String, String> b) =>
        a.entries.any((e) => b[e.key] != e.value);
    return gone(before.settings, next.settings) ||
        RecordKind.values.any(
          (kind) => gone(before.records[kind]!, next.records[kind]!),
        );
  }

  // EN: A refused write has two causes. The device refuses (no room): the file is sound
  //     and the caller must say the change was not saved. Or the file is damaged: write
  //     everything, this change included, to a new one.
  // FR: Une écriture refusée a deux causes. L'appareil refuse (plus de place) : le
  //     fichier est sain et l'appelant doit dire que le changement n'est pas
  //     enregistré. Ou le fichier est abîmé : tout écrire, ce changement compris, dans
  //     un nouveau.
  Future<bool> _rebuildIfDamaged(RecordContents contents) async {
    try {
      final state = await _files!.inspect();
      if (state == RecordFileState.sound || state == RecordFileState.newer) {
        return false;
      }
      _store = await _files.rebuild(_store!, contents);
      return true;
    } catch (_) {
      return false;
    }
  }

  // EN: Bring the spare up to date. A failure never fails the save that came before it,
  //     but after a deletion an outdated spare is removed: it would still hold what the
  //     user deleted.
  // FR: Mettre le double à jour. Un échec ne fait jamais échouer l'enregistrement qui
  //     précède, mais après une suppression un double périmé est retiré : il
  //     contiendrait encore ce que l'utilisateur a supprimé.
  Future<void> _refreshSpare({bool removed = false}) async {
    try {
      var state = await _files!.refreshSpare();
      if (state != RecordFileState.sound &&
          await _rebuildIfDamaged(_contents)) {
        state = await _files.refreshSpare();
      }
      if (state == RecordFileState.sound) return;
    } catch (_) {
      // EN: No room, most likely. See above.
      // FR: Plus de place, sans doute. Voir plus haut.
    }
    if (!removed) return;
    try {
      await _files!.forgetSpare();
    } catch (_) {}
  }

  // EN: Platform code reports failure by returning false or by throwing; both
  //     become one exception type.
  // FR: La plateforme signale un échec par un retour false ou une exception ; les
  //     deux deviennent un seul type d'exception.
  Future<void> _write(Future<bool> Function() action) async {
    bool ok;
    try {
      ok = await action();
    } catch (_) {
      ok = false;
    }
    if (!ok) throw const StorageWriteException();
  }

  // EN: Onboarding flags — read defaults to false (not yet shown) on first launch.
  // FR: Indicateurs d'accueil — la lecture retourne false (pas encore montré) au
  //     premier lancement.
  bool get disclaimerAcknowledged =>
      _prefs.getBool(_kDisclaimerAckKey) ?? false;

  Future<void> setDisclaimerAcknowledged() =>
      _prefs.setBool(_kDisclaimerAckKey, true);

  bool get backupReminderShown => _prefs.getBool(_kBackupReminderKey) ?? false;

  Future<void> setBackupReminderShown() =>
      _prefs.setBool(_kBackupReminderKey, true);

  // EN: User preferences (FR-20). All default to "not set" so a fresh install
  //     follows the phone (locale) and framework defaults (theme = system, scale
  //     = 1.0), never a value chosen behind the user's back.
  // FR: Préférences utilisateur (FR-20). Toutes par défaut « non définies » pour
  //     qu'une nouvelle installation suive le téléphone (locale) et les défauts du
  //     framework (thème = système, échelle = 1,0), jamais une valeur choisie dans
  //     le dos de l'utilisateur.
  String? get localeCode => _prefs.getString(_kLocaleKey);

  Future<void> setLocaleCode(String? code) async {
    if (code == null) {
      await _prefs.remove(_kLocaleKey);
    } else {
      await _prefs.setString(_kLocaleKey, code);
    }
  }

  String get themeModeName => _prefs.getString(_kThemeModeKey) ?? 'system';

  Future<void> setThemeModeName(String name) =>
      _prefs.setString(_kThemeModeKey, name);

  bool get highContrast => _prefs.getBool(_kHighContrastKey) ?? false;

  bool get appLock => _prefs.getBool(_kAppLockKey) ?? false;

  Future<void> setAppLock(bool value) =>
      _write(() => _prefs.setBool(_kAppLockKey, value));

  bool get hideReminderDetails =>
      _prefs.getBool(_kHideReminderDetailsKey) ?? true;

  Future<void> setHideReminderDetails(bool value) =>
      _write(() => _prefs.setBool(_kHideReminderDetailsKey, value));

  // EN: In the database, under the names they had in the settings file. A damaged value
  //     only falls back to the default (automatic table, home off), which changes no
  //     recorded day.
  // FR: Dans la base, sous les noms qu'ils avaient dans le fichier de réglages. Une
  //     valeur abîmée revient seulement à la valeur par défaut (tableau automatique,
  //     domicile désactivé), ce qui ne change aucun jour enregistré.
  String? get trackedPlacesJson => _contents.settings[OldRecords.trackedPlaces];

  Future<void> setTrackedPlacesJson(String? json) =>
      _saveSetting(OldRecords.trackedPlaces, json);

  List<String> get expandedPlaces =>
      _prefs.getStringList(_kExpandedPlacesKey) ?? const [];

  Future<void> setExpandedPlaces(List<String> codes) =>
      _prefs.setStringList(_kExpandedPlacesKey, codes);

  String? get homeBaseJson => _contents.settings[OldRecords.home];

  Future<void> setHomeBaseJson(String json) =>
      _saveSetting(OldRecords.home, json);

  bool get placesNoteShown => _prefs.getBool(_kPlacesNoteKey) ?? false;

  bool get workEnabled => _prefs.getBool(_kWorkEnabledKey) ?? false;

  Future<void> setWorkEnabled(bool value) =>
      _write(() => _prefs.setBool(_kWorkEnabledKey, value));

  bool get listByJourney => _prefs.getBool(_kListByJourneyKey) ?? false;

  Future<void> setListByJourney(bool value) =>
      _write(() => _prefs.setBool(_kListByJourneyKey, value));

  Future<void> setPlacesNoteShown() => _prefs.setBool(_kPlacesNoteKey, true);

  Future<void> setHighContrast(bool value) =>
      _prefs.setBool(_kHighContrastKey, value);

  double get textScale => _prefs.getDouble(_kTextScaleKey) ?? 1.0;

  Future<void> setTextScale(double value) =>
      _prefs.setDouble(_kTextScaleKey, value);
}
