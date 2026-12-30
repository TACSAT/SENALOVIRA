// EN: Reads the records as versions before the database kept them: JSON lists in the
//     phone's settings file. Used for the one copy into the database, and never writes
//     a record. Every older format is still understood here, so this file must stay for
//     as long as someone may update from such a version.
// FR: Lit les enregistrements tels que les gardaient les versions d'avant la base de
//     données : des listes JSON dans le fichier de réglages du téléphone. Sert à l'unique
//     copie vers la base, et n'écrit jamais d'enregistrement. Tous les anciens formats y
//     sont encore compris ; ce fichier doit donc rester tant que quelqu'un peut mettre à
//     jour depuis une telle version.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'package:snowbird_in_usa_tracker/models/day_alert.dart';
import 'package:snowbird_in_usa_tracker/models/day_visit.dart';
import 'package:snowbird_in_usa_tracker/models/trip.dart';
import 'package:snowbird_in_usa_tracker/services/record_store.dart';

class OldRecords {
  // EN: Last format the settings file ever had. 1 = a bare JSON list. 2 = an envelope
  //     {"schemaVersion", "trips"|"alerts"}. 3 = every stay carries a "place" (a stay
  //     without one is read as the United States, MIG-1). Never raise it: newer formats
  //     exist only in the database.
  // FR: Dernier format qu'ait eu le fichier de réglages. 1 = une simple liste JSON. 2 =
  //     une enveloppe {"schemaVersion", "trips"|"alerts"}. 3 = chaque séjour porte un
  //     « place » (un séjour sans lieu est lu comme les États-Unis, MIG-1). Ne jamais
  //     l'augmenter : les formats plus récents n'existent que dans la base.
  static const lastVersion = 3;

  static const _lists = {
    RecordKind.stays: ('snowbird.trips.v1', 'trips'),
    RecordKind.visits: ('snowbird.visits.v1', 'visits'),
    RecordKind.alerts: ('snowbird.alerts.v1', 'alerts'),
  };
  static const home = 'snowbird.home.v1';
  static const trackedPlaces = 'snowbird.places.tracked.v1';
  static const _checked = 'snowbird.flags.missingChecked.v1';

  final contents = RecordContents();

  // EN: The same records already read, by id, so the app need not read them again.
  // FR: Les mêmes enregistrements déjà lus, par id, pour que l'appli n'ait pas à les
  //     relire.
  final parsed = {
    for (final kind in RecordKind.values) kind: <String, Object>{},
  };

  // EN: Lists written by an app newer than [lastVersion]: not readable here.
  // FR: Listes écrites par une appli plus récente que [lastVersion] : illisibles ici.
  final newer = <RecordKind>{};

  // EN: Lists with something unreadable found now, not at an earlier launch.
  // FR: Listes où quelque chose d'illisible est trouvé maintenant, pas à un lancement
  //     précédent.
  final damaged = <RecordKind>{};

  // EN: Stays saved before places existed, for the "what is new" note (MIG-4).
  // FR: Séjours enregistrés avant les lieux, pour la note « quoi de neuf » (MIG-4).
  bool hadOlderStays = false;

  // EN: How many originals set aside the user had already checked against.
  // FR: Combien d'originaux mis de côté l'utilisateur avait déjà comparés.
  int checked = 0;

  OldRecords.read(SharedPreferences prefs) {
    // EN: get(), never the typed getters, which throw on a wrong type and would stop
    //     the app before its first screen.
    // FR: get(), jamais les accesseurs typés, qui lancent une exception sur un mauvais
    //     type et arrêteraient l'appli avant son premier écran.
    for (final MapEntry(key: kind, value: (key, field)) in _lists.entries) {
      final kept = prefs.get('$key.quarantine');
      if (kept is List) {
        contents.setAside[kind]!.addAll(kept.map((e) => '$e'));
      }
      _readList(prefs.get(key), kind, field);
    }
    for (final name in [home, trackedPlaces]) {
      final value = prefs.get(name);
      if (value is String) contents.settings[name] = value;
    }
    final count = prefs.get(_checked);
    if (count is int) checked = count;
  }

  // EN: Remove the old copy, once the database has proved itself. A failure is
  //     harmless: the next launch tries again.
  // FR: Retirer l'ancienne copie, une fois que la base a fait ses preuves. Un échec est
  //     sans danger : le lancement suivant réessaie.
  static Future<void> forget(SharedPreferences prefs) async {
    final names = [
      for (final (key, _) in _lists.values)
        for (final suffix in ['', '.quarantine', '.premigration'])
          '$key$suffix',
      home,
      trackedPlaces,
      _checked,
    ];
    for (final name in names) {
      try {
        if (prefs.containsKey(name)) await prefs.remove(name);
      } catch (_) {}
    }
  }

  static (String, Map<String, dynamic>, Object) _reread(
    RecordKind kind,
    Map<String, dynamic> json,
  ) {
    switch (kind) {
      case RecordKind.stays:
        final stay = Trip.fromJson(json);
        return (stay.id, stay.toJson(), stay);
      case RecordKind.visits:
        final visit = DayVisit.fromJson(json);
        return (visit.id, visit.toJson(), visit);
      case RecordKind.alerts:
        final alert = DayAlert.fromJson(json);
        return (alert.id, alert.toJson(), alert);
    }
  }

  // EN: Bad records are skipped one by one so they never hide the good ones, and then
  //     the whole original text is set aside.
  // FR: Les enregistrements fautifs sont ignorés un à un pour ne jamais masquer les
  //     bons, et tout le texte original est alors mis de côté.
  void _readList(Object? stored, RecordKind kind, String field) {
    if (stored == null || stored == '') return;
    final raw = stored.toString();
    void setAside() {
      damaged.add(kind);
      contents.setAside[kind]!.add(raw);
    }

    final List<dynamic> list;
    var version = 1;
    try {
      if (stored is! String) throw const FormatException('Not a string.');
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        list = decoded;
      } else {
        version = (decoded as Map)['schemaVersion'] as int;
        if (version > lastVersion) {
          newer.add(kind);
          return;
        }
        list = decoded[field] as List;
      }
    } catch (_) {
      setAside();
      return;
    }

    final records = contents.records[kind]!;
    for (final item in list) {
      // EN: Catch everything: no single record, however damaged, may prevent the app
      //     from opening.
      // FR: Tout intercepter : aucun enregistrement, si abîmé soit-il, ne doit empêcher
      //     l'appli de s'ouvrir.
      try {
        var (id, json, record) = _reread(kind, item as Map<String, dynamic>);
        // EN: Two records with one id would become one in the database. The second
        //     gets an id of its own, so neither is lost.
        // FR: Deux enregistrements de même id n'en feraient qu'un dans la base. Le
        //     second reçoit son propre id ; aucun n'est perdu.
        if (records.containsKey(id)) {
          (id, json, record) =
              _reread(kind, {...json, 'id': const Uuid().v4()});
        }
        records[id] = jsonEncode(json);
        parsed[kind]![id] = record;
      } catch (_) {
        setAside();
      }
    }
    if (kind == RecordKind.stays && version < 3 && records.isNotEmpty) {
      hadOlderStays = true;
    }
  }
}
