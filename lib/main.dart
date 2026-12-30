// EN: Application entry point. Responsibilities:
//     1. Initialise the Flutter binding (required before any plugin channel call).
//     2. Open the preferences and the records database (async, once at startup).
//     3. Wire the dependency graph: preferences + database → StorageService →
//        TripRepository → Provider → SnowBirdApp.
//     4. Hand off to runApp() — nothing else happens here.
//
//     Why resolve everything here rather than lazily inside widgets?
//     Because opening the storage is async, and resolving it at the root avoids the "loading shimmer" anti-pattern where the trip list flashes
//     empty before data arrives. By the time the first widget builds, the data is
//     already in memory.
//
//     Privacy / security note: no analytics SDK, crash reporter, or network
//     initialisation happens here. The app makes zero outbound connections.
//
// FR: Point d'entrée de l'application. Responsabilités :
//     1. Initialiser le binding Flutter (requis avant tout appel de canal plugin).
//     2. Ouvrir les préférences et la base des enregistrements (asynchrone, une fois
//        au démarrage).
//     3. Câbler le graphe de dépendances : préférences + base → StorageService →
//        TripRepository → Provider → SnowBirdApp.
//     4. Déléguer à runApp() — rien d'autre ne se passe ici.
//
//     Pourquoi tout résoudre ici plutôt que paresseusement dans les widgets ?
//     Parce que l'ouverture du stockage est asynchrone, et la résoudre à la racine évite l'anti-patron « shimmer de chargement » où la liste des
//     séjours clignote vide avant l'arrivée des données. Quand le premier widget
//     se construit, les données sont déjà en mémoire.
//
//     Note confidentialité / sécurité : aucun SDK d'analyse, rapport de plantage
//     ou initialisation réseau ne se passe ici. L'appli n'effectue aucune
//     connexion sortante.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snowbird_in_usa_tracker/services/alert_scheduler.dart';
import 'package:snowbird_in_usa_tracker/services/notification_service.dart';
import 'package:snowbird_in_usa_tracker/services/record_exporter.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:snowbird_in_usa_tracker/state/alert_repository.dart';
import 'package:snowbird_in_usa_tracker/state/presence_settings.dart';
import 'package:snowbird_in_usa_tracker/state/settings_controller.dart';
import 'package:snowbird_in_usa_tracker/state/trip_repository.dart';
import 'package:snowbird_in_usa_tracker/app.dart';

void main() async {
  // EN: Must be called before any plugin (SharedPreferences) can be accessed.
  //     The Flutter test runner calls this automatically; production apps must
  //     call it explicitly when main() is async.
  // FR: Doit être appelé avant tout accès à un plugin (SharedPreferences). Le
  //     runner de test Flutter l'appelle automatiquement ; les applis de
  //     production doivent l'appeler explicitement quand main() est asynchrone.
  WidgetsFlutterBinding.ensureInitialized();

  // EN: The PDF fonts are files, not a package, so Flutter does not list their licence
  //     by itself. Read only when someone opens the licences page.
  // FR: Les polices du PDF sont des fichiers, pas un paquet ; Flutter n'ajoute donc pas
  //     leur licence de lui-même. Lue seulement à l'ouverture de la page des licences.
  LicenseRegistry.addLicense(fontLicences);
  LicenseRegistry.addLicense(androidLicences);
  LicenseRegistry.addLicense(fmdbLicence);

  // EN: A copy of the record left by an interrupted export must not stay on the phone
  //     (PRIVACY.md). Waited for, so it cannot delete an export being made; it takes one
  //     look at a folder, and never throws.
  // FR: Une copie de la fiche laissée par un export interrompu ne doit pas rester sur le
  //     téléphone (PRIVACY.md). On l'attend, pour qu'il ne supprime pas un export en
  //     cours ; il ne fait que regarder un dossier, et ne lève jamais d'exception.
  await RecordExporter.clearLeftovers();

  final prefs = await SharedPreferences.getInstance();
  final storage = await StorageService.open(prefs);
  final tripRepository = TripRepository(storage);

  // EN: User preferences (language / theme / text size). Loaded synchronously from
  //     the already-resolved SharedPreferences so the first frame renders in the
  //     user's chosen locale and theme with no flash of the wrong one.
  // FR: Préférences utilisateur (langue / thème / taille du texte). Chargées de
  //     manière synchrone depuis les SharedPreferences déjà résolues pour que la
  //     première image s'affiche dans la locale et le thème choisis, sans
  //     clignotement du mauvais réglage.
  final settingsController = SettingsController(storage);
  final presenceSettings = PresenceSettings(storage);

  // EN: Local notification stack. init() loads the timezone database and the
  //     plugin but requests NO permission — that happens only when the user
  //     creates their first alert. If init fails (e.g. an unsupported
  //     platform), the service degrades to a no-op and the rest of the app is
  //     unaffected.
  // FR: Pile de notifications locales. init() charge la base des fuseaux et le
  //     plugin mais ne demande AUCUNE permission — cela n'arrive que lorsque
  //     l'utilisateur crée sa première alerte. Si init échoue (p. ex. une
  //     plateforme non prise en charge), le service se dégrade en no-op et le
  //     reste de l'appli n'est pas affecté.
  final notificationService = NotificationService(
    locale: () => settingsController.locale,
    hidden: () => settingsController.remindersHidden,
  );
  await notificationService.init();

  final alertRepository = AlertRepository(
    storage,
    tripRepository,
    scheduler: notificationService,
  );

  // EN: Bring the OS schedule up to date now, whenever the app returns to the front,
  //     and when the language or the hiding of details changes (see AlertRepository.refresh). Not awaited: the
  //     first screen must not wait for the notification stack.
  // FR: Mettre à jour l'horaire de l'OS maintenant, à chaque retour à l'avant-plan et
  //     au changement de langue ou du masquage des détails (voir AlertRepository.refresh). Sans attente : le
  //     premier écran ne doit pas dépendre de la pile de notifications.
  unawaited(alertRepository.refresh());
  AppLifecycleListener(onResume: alertRepository.refresh);
  (Locale?, bool) wording() =>
      (settingsController.locale, settingsController.remindersHidden);
  var scheduled = wording();
  settingsController.addListener(() {
    if (wording() == scheduled) return;
    scheduled = wording();
    unawaited(alertRepository.refresh());
  });

  runApp(
    // EN: .value constructors because the instances are already built above —
    //     Provider must not dispose them; the app's lifetime IS theirs.
    //     NotificationService is exposed under its AlertScheduler interface so
    //     widgets never see the plugin type.
    // FR: Constructeurs .value car les instances sont déjà construites
    //     ci-dessus — Provider ne doit pas les détruire ; leur durée de vie est
    //     celle de l'appli. NotificationService est exposé sous son interface
    //     AlertScheduler pour que les widgets ne voient jamais le type du plugin.
    MultiProvider(
      providers: [
        // EN: StorageService is exposed so the onboarding flow (disclaimer +
        //     one-time backup reminder) can read and set its one-shot flags.
        // FR: StorageService est exposé pour que le parcours d'accueil
        //     (avertissement + rappel de sauvegarde unique) puisse lire et fixer
        //     ses indicateurs à usage unique.
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider<SettingsController>.value(
          value: settingsController,
        ),
        ChangeNotifierProvider<TripRepository>.value(value: tripRepository),
        ChangeNotifierProvider<PresenceSettings>.value(
          value: presenceSettings,
        ),
        ChangeNotifierProvider<AlertRepository>.value(value: alertRepository),
        Provider<AlertScheduler>.value(value: notificationService),
      ],
      child: const SnowBirdApp(),
    ),
  );
}

Stream<LicenseEntry> fontLicences() async* {
  yield LicenseEntryWithLineBreaks(
    const ['Roboto'],
    await rootBundle.loadString('assets/fonts/LICENSE.txt'),
  );
}

// EN: sqflite contains FMDB in its iPhone code only, with a licence of its own that
//     Flutter does not find by itself.
// FR: sqflite contient FMDB dans son code iPhone seulement, avec sa propre licence que
//     Flutter ne trouve pas de lui-même.
Stream<LicenseEntry> fmdbLicence() async* {
  if (defaultTargetPlatform != TargetPlatform.iOS) return;
  yield LicenseEntryWithLineBreaks(
    const ['FMDB'],
    await rootBundle.loadString('assets/licences/fmdb.txt'),
  );
}

// EN: Google's libraries for the age signal are in the Android app only, and are not Dart
//     packages. tools/collect_android_licences.py gathers their notices.
// FR: Les bibliothèques de Google pour le signal d'âge sont dans l'appli Android seulement
//     et ne sont pas des paquets Dart. tools/collect_android_licences.py rassemble leurs
//     avis.
Stream<LicenseEntry> androidLicences() async* {
  if (defaultTargetPlatform != TargetPlatform.android) return;
  final entries = jsonDecode(
    await rootBundle.loadString('assets/licences/google_play.json'),
  ) as List<dynamic>;
  for (final entry in entries.cast<Map<String, dynamic>>()) {
    yield LicenseEntryWithLineBreaks(
      (entry['packages'] as List<dynamic>).cast<String>(),
      entry['text'] as String,
    );
  }
}
