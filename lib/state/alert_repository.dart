// EN: Single source of truth for user-defined alerts at runtime — the exact
//     counterpart of TripRepository, with one extra responsibility: whenever
//     the alerts OR the trips change, it recomputes each enabled alert's
//     projected reach date (pure DayCounter math over actual + planned trips)
//     and hands the resulting schedule to the AlertScheduler.
//
//     POSITIONING (PLAN.md): this class never invents an alert, a threshold,
//     or a default — it only stores and schedules what the user explicitly
//     created. Zero alerts is the shipped state.
//
// FR: Source de vérité unique pour les alertes définies par l'utilisateur à
//     l'exécution — l'exact pendant de TripRepository, avec une responsabilité
//     de plus : à chaque changement des alertes OU des séjours, il recalcule la
//     date d'atteinte projetée de chaque alerte active (calcul pur DayCounter
//     sur les séjours réels + planifiés) et remet l'horaire résultant à
//     l'AlertScheduler.
//
//     POSITIONNEMENT (PLAN.md) : cette classe n'invente jamais une alerte, un
//     seuil ou une valeur par défaut — elle ne stocke et planifie que ce que
//     l'utilisateur a explicitement créé. Zéro alerte est l'état livré.

import 'package:flutter/foundation.dart';

import 'package:snowbird_in_usa_tracker/logic/alert_math.dart';
import 'package:snowbird_in_usa_tracker/logic/day_counter.dart';
import 'package:snowbird_in_usa_tracker/logic/presence_ledger.dart';
import 'package:snowbird_in_usa_tracker/models/day_alert.dart';
import 'package:snowbird_in_usa_tracker/models/day_visit.dart';
import 'package:snowbird_in_usa_tracker/models/trip.dart';
import 'package:snowbird_in_usa_tracker/services/alert_scheduler.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:snowbird_in_usa_tracker/state/trip_repository.dart';

typedef _Keep = bool Function(TripStatus status, DateTime start);

// EN: Where one alert stands, for the list and for the reminder.
// FR: Où en est une alerte, pour la liste et pour le rappel.
class AlertStatus {
  // EN: Met today on recorded days alone.
  // FR: Atteinte aujourd'hui avec les seuls jours consignés.
  final bool reached;

  // EN: Met today only if past plans happened.
  // FR: Atteinte aujourd'hui seulement si des projets passés ont eu lieu.
  final bool reachedOnlyWithPlans;

  // EN: The next date the target is reached, or null; and whether that date
  //     depends on planned days.
  // FR: La prochaine date où la cible est atteinte, ou null ; et si cette date
  //     dépend de jours planifiés.
  final DateTime? reachDate;
  final bool countsPlans;

  // EN: Planned days up to today, in this alert's window, not confirmed as actual.
  // FR: Jours planifiés jusqu'à aujourd'hui, dans la fenêtre de l'alerte, non
  //     confirmés comme réels.
  final int unconfirmedDays;

  const AlertStatus({
    required this.reached,
    required this.reachDate,
    this.reachedOnlyWithPlans = false,
    this.countsPlans = false,
    this.unconfirmedDays = 0,
  });
}

class AlertRepository extends ChangeNotifier {
  final StorageService _storage;
  final TripRepository _tripRepository;

  // EN: Nullable so unit tests (and any future platform without notification
  //     support) can run the repository with no scheduler at all — persistence
  //     and state behave identically, only OS scheduling is skipped.
  // FR: Nullable pour que les tests unitaires (et toute plateforme future sans
  //     support de notifications) puissent exécuter le dépôt sans aucun
  //     planificateur — persistance et état se comportent pareil, seule la
  //     planification OS est omise.
  final AlertScheduler? _scheduler;

  final List<DayAlert> _alerts = [];

  // EN: Clock injection for testability — production uses DateTime.now.
  // FR: Injection d'horloge pour la testabilité — la production utilise
  //     DateTime.now.
  final DateTime Function() _now;

  AlertRepository(
    this._storage,
    this._tripRepository, {
    AlertScheduler? scheduler,
    DateTime Function()? now,
  })  : _scheduler = scheduler,
        _now = now ?? DateTime.now {
    _alerts.addAll(_storage.loadAlerts());

    // EN: Trips are an input to every reach-date projection, so any trip
    //     mutation must trigger a reschedule. The listener is removed in
    //     dispose() to avoid leaking this repository through the trip one.
    // FR: Les séjours sont une entrée de chaque projection de date d'atteinte,
    //     donc toute mutation de séjour doit déclencher une replanification. Le
    //     listener est retiré dans dispose() pour ne pas faire fuir ce dépôt à
    //     travers celui des séjours.
    _tripRepository.addListener(_onTripsChanged);
  }

  // EN: Alerts sorted by threshold (smallest target first) — a stable, neutral
  //     ordering. Unmodifiable view, same contract as TripRepository.trips.
  // FR: Alertes triées par seuil (plus petite cible d'abord) — un ordre stable
  //     et neutre. Vue non modifiable, même contrat que TripRepository.trips.
  List<DayAlert> get alerts {
    final sorted = List<DayAlert>.from(_alerts)
      ..sort((a, b) => a.thresholdDays.compareTo(b.thresholdDays));
    return List.unmodifiable(sorted);
  }

  int get alertCount => _alerts.length;

  Future<void> addAlert(DayAlert alert) => _commit([..._alerts, alert]);

  Future<void> updateAlert(DayAlert updated) async {
    final index = _alerts.indexWhere((a) => a.id == updated.id);
    if (index == -1) return;
    await _commit([..._alerts]..[index] = updated);
  }

  Future<void> deleteAlert(String id) async {
    final kept = _alerts.where((a) => a.id != id).toList();
    if (kept.length != _alerts.length) await _commit(kept);
  }

  // EN: Publish the new list immediately so a following call builds on it, and put
  //     the old one back if the device refuses the write: the screen must not show
  //     an alert that was not saved.
  // FR: Publier la nouvelle liste tout de suite pour qu'un appel suivant parte
  //     d'elle, et remettre l'ancienne si l'appareil refuse l'écriture : l'écran ne
  //     doit pas montrer une alerte non enregistrée.
  Future<void> _commit(List<DayAlert> next) async {
    final previous = List.of(_alerts);
    _replace(next);
    try {
      await _storage.saveAlerts(next);
    } on StorageWriteException {
      _replace(previous);
      notifyListeners();
      rethrow;
    }
    await refresh();
    notifyListeners();
  }

  void _replace(List<DayAlert> next) => _alerts
    ..clear()
    ..addAll(next);

  // EN: Compute the current schedule: for each ENABLED alert, project the
  //     first date its user-set target is reached (actual + planned trips —
  //     projecting forward is the feature), derive the delivery moment from
  //     the user's chosen time and lead, and keep only moments still in the
  //     future. Exposed for the UI (to display "projected for …") and used
  //     internally before every handoff to the scheduler.
  // FR: Calculer l'horaire courant : pour chaque alerte ACTIVE, projeter la
  //     première date où sa cible est atteinte (séjours réels + planifiés — la
  //     projection est la raison d'être), dériver l'instant de livraison de
  //     l'heure et du préavis choisis, et ne garder que les instants encore
  //     futurs. Exposé pour l'interface (afficher « projeté pour… ») et utilisé
  //     en interne avant chaque remise au planificateur.
  List<ScheduledAlert> computeSchedule() {
    final now = _now();

    final schedule = <ScheduledAlert>[];
    for (final alert in _alerts) {
      if (!alert.enabled) continue;

      final status = statusOf(alert);
      final reachDate = status.reachDate;
      if (reachDate == null) continue;

      final fireMoment = alert.fireMomentFor(reachDate);
      if (!fireMoment.isAfter(now)) continue;

      schedule.add(
        ScheduledAlert(
          alert: alert,
          reachDate: reachDate,
          fireMoment: fireMoment,
          countsPlans: status.countsPlans,
        ),
      );
    }
    return schedule;
  }

  // EN: Where an alert stands today. Recorded days alone decide [AlertStatus.reached];
  //     plans may only move the forecast, and the result says when they do.
  //
  //     One case needs care: an unconfirmed plan already carries the count past the
  //     target, but the recorded days do not. The crossing with plans is then behind
  //     us, so searching for it would find nothing and the reminder for the day the
  //     recorded days get there would be lost. The forecast then leaves out plans
  //     that have already started.
  // FR: Où en est une alerte aujourd'hui. Seuls les jours consignés décident de
  //     [AlertStatus.reached] ; les projets ne peuvent que déplacer la projection, et
  //     le résultat dit quand ils le font.
  //
  //     Un cas demande de l'attention : un projet non confirmé porte déjà le compte
  //     au-delà de la cible, mais pas les jours consignés. Le franchissement avec
  //     projets est alors derrière nous ; le chercher ne donnerait rien, et le rappel
  //     du jour où les jours consignés y arrivent serait perdu. La projection écarte
  //     alors les projets déjà commencés.
  AlertStatus statusOf(DayAlert alert) {
    final now = _now();
    final today = DateTime(now.year, now.month, now.day);
    if (alert.kind == AlertKind.sinceLastVisit) {
      // EN: Measured from the last ACTUAL departure, so plans play no part.
      //     "Time since last visit" takes a place too (FEA-1). Calendar arithmetic
      //     goes through the DateTime constructor so it stays DST-safe.
      // FR: Mesuré depuis le dernier départ RÉEL : les projets n'y jouent aucun
      //     rôle. « Temps depuis le dernier séjour » prend aussi un lieu (FEA-1).
      //     L'arithmétique passe par le constructeur DateTime pour rester sûre face
      //     à l'heure d'été.
      final last = DayCounter.lastDeparture(
        trips: _tripRepository.countedStays,
        place: alert.place,
      );
      final reach = last == null
          ? null
          : DateTime(last.year, last.month, last.day + alert.thresholdDays);
      return AlertStatus(
        reached: reach != null && !reach.isAfter(today),
        reachDate: reach,
      );
    }

    bool recorded(TripStatus status, DateTime start) =>
        status == TripStatus.actual;
    bool all(TripStatus status, DateTime start) => true;
    bool startedPlansLeftOut(TripStatus status, DateTime start) =>
        status == TripStatus.actual || start.isAfter(today);

    final recordedDays = _countToday(alert, today, recorded);
    final withPlans = _countToday(alert, today, all);
    final reached = recordedDays >= alert.thresholdDays;
    final onlyWithPlans = !reached && withPlans >= alert.thresholdDays;

    var reachDate = _firstReach(alert, today, all);
    if (onlyWithPlans && reachDate != today) {
      reachDate = _firstReach(alert, today, startedPlansLeftOut) ?? reachDate;
    }
    return AlertStatus(
      reached: reached,
      reachedOnlyWithPlans: onlyWithPlans,
      reachDate: reachDate,
      countsPlans:
          reachDate != null && reachDate != _firstReach(alert, today, recorded),
      unconfirmedDays: withPlans - recordedDays,
    );
  }

  // EN: What is known about an alert's reminder, or null when there is nothing to say:
  //     the alert is off, has no date to remind of, or the phone has not answered yet.
  //     A blocked phone is reported even without a date, so the user can put it right
  //     before a trip gives the alert one.
  // FR: Ce que l'on sait du rappel d'une alerte, ou null s'il n'y a rien à dire :
  //     l'alerte est inactive, n'a aucune date à rappeler, ou le téléphone n'a pas encore
  //     répondu. Un téléphone qui bloque est signalé même sans date, pour que
  //     l'utilisateur puisse y remédier avant qu'un séjour n'en donne une.
  ReminderDelivery? deliveryOf(DayAlert alert) {
    final report = _report;
    if (!alert.enabled || report == null) return null;
    final reachDate = projectedReachDate(alert);
    if (reachDate != null) {
      final now = _now();
      if (!alert.fireMomentFor(reachDate).isAfter(now)) {
        final today = DateTime(now.year, now.month, now.day);
        return reachDate.isBefore(today) ? null : ReminderDelivery.passed;
      }
    }
    if (report.blocked) return ReminderDelivery.blocked;
    return reachDate == null ? null : report.byAlertId[alert.id];
  }

  DateTime? projectedReachDate(DayAlert alert) => statusOf(alert).reachDate;

  bool isReached(DayAlert alert) => statusOf(alert).reached;

  // EN: The count over the alert's window ending today, over the stays and visits
  //     that [keep] accepts.
  // FR: Le compte sur la fenêtre de l'alerte se terminant aujourd'hui, pour les
  //     séjours et visites que [keep] accepte.
  int _countToday(DayAlert alert, DateTime today, _Keep keep) =>
      _needsLedger(alert)
          ? AlertMath.countInLastDays(
              stays: _stays(_tripRepository.trips, keep),
              visits: _visits(keep),
              place: alert.place,
              convention: alert.convention,
              measure: alert.measure,
              windowDays: alert.windowDays,
              today: today,
            )
          : DayCounter.countDaysInLastDays(
              trips: _stays(_tripRepository.countedStays, keep),
              days: alert.windowDays,
              today: today,
              includeStatuses: const {TripStatus.actual, TripStatus.planned},
              place: alert.place,
            );

  // EN: The first date from today on where that count rises to the target.
  // FR: La première date à partir d'aujourd'hui où ce compte monte à la cible.
  DateTime? _firstReach(DayAlert alert, DateTime today, _Keep keep) =>
      _needsLedger(alert)
          ? AlertMath.firstDateReaching(
              stays: _stays(_tripRepository.trips, keep),
              visits: _visits(keep),
              place: alert.place,
              convention: alert.convention,
              measure: alert.measure,
              thresholdDays: alert.thresholdDays,
              windowDays: alert.windowDays,
              from: today,
              crossingOnly: true,
            )
          : DayCounter.firstDateReachingThreshold(
              trips: _stays(_tripRepository.countedStays, keep),
              thresholdDays: alert.thresholdDays,
              windowDays: alert.windowDays,
              from: today,
              crossingOnly: true,
              place: alert.place,
            );

  static List<Trip> _stays(List<Trip> stays, _Keep keep) => [
        for (final s in stays)
          if (keep(s.status, s.arrivalDate)) s,
      ];

  List<DayVisit> _visits(_Keep keep) => [
        for (final v in _tripRepository.visits)
          if (keep(v.status, v.date)) v,
      ];

  // EN: Any-part presence keeps the original DayCounter path (and its tests);
  //     end of day and days worked go through the ledger.
  // FR: La présence toute partie garde le chemin d'origine de DayCounter (et
  //     ses tests) ; la fin de journée et les jours travaillés passent par le
  //     registre.
  static bool _needsLedger(DayAlert alert) =>
      alert.convention != CountingConvention.anyPart ||
      alert.measure != AlertMeasure.present;

  Future<void> _onTripsChanged() async {
    // EN: Trip data changed — reach dates may have moved. No persistence
    //     needed (alerts themselves are unchanged), only rescheduling.
    // FR: Les données de séjour ont changé — les dates d'atteinte ont pu
    //     bouger. Pas de persistance nécessaire (les alertes elles-mêmes sont
    //     inchangées), seulement une replanification.
    await refresh();
  }

  // EN: Send the current schedule to the OS. Also called at launch, on resume and on
  //     a language change, since a phone restore, a new time zone or a new language
  //     all make the OS copy stale without any data change here.
  //
  //     Runs never overlap (a cancel from one could erase the other's work); a call
  //     made during a run triggers one more with the newest data. A failure is
  //     contained: the alert is already saved, and the next refresh retries.
  // FR: Envoyer l'horaire courant à l'OS. Aussi appelé au lancement, au retour à
  //     l'avant-plan et au changement de langue, car une restauration du téléphone,
  //     un nouveau fuseau ou une nouvelle langue périment la copie de l'OS sans
  //     aucun changement de données ici.
  //
  //     Les passes ne se chevauchent jamais (l'annulation de l'une effacerait le
  //     travail de l'autre) ; un appel pendant une passe en déclenche une de plus
  //     avec les données les plus récentes. Un échec est contenu : l'alerte est déjà
  //     enregistrée et le prochain rafraîchissement réessaie.
  Future<void> refresh() {
    if (_scheduler == null) return Future<void>.value();
    _stale = true;
    return _running ??= _drain();
  }

  // EN: What the phone answered at the last pass; null before the first one. Never
  //     stored: it describes this phone now, and every launch asks again.
  // FR: Ce que le téléphone a répondu à la dernière passe ; null avant la première.
  //     Jamais enregistré : cela décrit ce téléphone maintenant, et chaque lancement
  //     redemande.
  ScheduleReport? _report;

  bool _disposed = false;
  bool _stale = false;
  Future<void>? _running;

  Future<void> _drain() async {
    while (_stale) {
      _stale = false;
      var schedule = const <ScheduledAlert>[];
      try {
        schedule = computeSchedule();
        _report = await _scheduler?.reschedule(schedule);
      } catch (e) {
        _report = ScheduleReport.all(schedule, ReminderDelivery.failed);
        debugPrint('[AlertRepository] Scheduling failed: ${e.runtimeType}');
        await null;
      }
    }
    _running = null;
    // EN: A pass started by a launch or a return to the app ends after the screen was
    //     drawn; tell it. The guard covers a pass that outlives this object.
    // FR: Une passe lancée au démarrage ou au retour dans l'appli se termine après le
    //     dessin de l'écran ; le prévenir. La garde couvre une passe qui survit à cet
    //     objet.
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _tripRepository.removeListener(_onTripsChanged);
    super.dispose();
  }
}
