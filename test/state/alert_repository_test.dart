// EN: Tests for AlertRepository — persistence, the scheduling policy (what is
//     handed to the AlertScheduler and when), and reaction to trip changes.
//     Uses a fake scheduler and mocked SharedPreferences: no platform channels.
//
// FR: Tests d'AlertRepository — persistance, politique de planification (ce qui
//     est remis à l'AlertScheduler et quand) et réaction aux changements de
//     séjours. Utilise un planificateur factice et SharedPreferences simulé :
//     aucun canal de plateforme.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snowbird_in_usa_tracker/logic/presence_ledger.dart';
import 'package:snowbird_in_usa_tracker/models/day_alert.dart';
import 'package:snowbird_in_usa_tracker/models/day_visit.dart';
import 'package:snowbird_in_usa_tracker/models/place.dart';
import 'package:snowbird_in_usa_tracker/models/trip.dart';
import 'package:snowbird_in_usa_tracker/services/alert_scheduler.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:snowbird_in_usa_tracker/state/alert_repository.dart';
import 'package:snowbird_in_usa_tracker/state/trip_repository.dart';

import '../support/test_storage.dart';

// EN: Fake scheduler that records every reschedule call for assertions.
// FR: Planificateur factice qui enregistre chaque appel de replanification
//     pour les assertions.
class RecordingScheduler implements AlertScheduler {
  final List<List<ScheduledAlert>> calls = [];
  List<ScheduledAlert> get last => calls.last;

  // EN: What the phone answers; by default it accepts everything.
  // FR: Ce que répond le téléphone ; par défaut il accepte tout.
  ScheduleReport Function(List<ScheduledAlert>) answer =
      (schedule) => ScheduleReport.all(schedule, ReminderDelivery.scheduled);

  @override
  Future<bool> ensurePermissions() async => true;

  @override
  Future<ScheduleReport> reschedule(List<ScheduledAlert> schedule) async {
    calls.add(schedule);
    return answer(schedule);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // EN: Fixed "now" so projections are deterministic: Jan 15 2025, 12:00.
  // FR: « Maintenant » fixe pour des projections déterministes :
  //     15 jan. 2025, 12 h.
  final fixedNow = DateTime(2025, 1, 15, 12, 0);

  Future<(AlertRepository, TripRepository, RecordingScheduler)> build() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = await openStorage(prefs);
    final tripRepo = TripRepository(storage);
    final scheduler = RecordingScheduler();
    final alertRepo = AlertRepository(
      storage,
      tripRepo,
      scheduler: scheduler,
      now: () => fixedNow,
    );
    return (alertRepo, tripRepo, scheduler);
  }

  test('adding an alert persists it and schedules the projected fire moment',
      () async {
    final (alertRepo, tripRepo, scheduler) = await build();

    // EN: 31 actual days in Dec 2024 + planned Feb–Apr trip: the 75-day target
    //     in a 365-day window is reached Mar 16 2025 (same maths as the engine
    //     test), so the notification must be scheduled for Mar 16, 09:00.
    // FR: 31 jours réels en déc. 2024 + séjour planifié fév.–avr. : la cible de
    //     75 jours dans une fenêtre de 365 jours est atteinte le 16 mars 2025
    //     (mêmes calculs que le test du moteur), donc la notification doit être
    //     planifiée le 16 mars à 9 h.
    await tripRepo.addTrip(
      Trip.create(
        arrivalDate: DateTime(2024, 12, 1),
        departureDate: DateTime(2024, 12, 31),
        status: TripStatus.actual,
      ),
    );
    await tripRepo.addTrip(
      Trip.create(
        arrivalDate: DateTime(2025, 2, 1),
        departureDate: DateTime(2025, 4, 30),
        status: TripStatus.planned,
      ),
    );

    await alertRepo.addAlert(
      DayAlert.create(
        thresholdDays: 75,
        windowDays: 365,
        hour: 9,
        minute: 0,
      ),
    );

    expect(alertRepo.alertCount, 1);
    expect(scheduler.last, hasLength(1));
    expect(scheduler.last.single.reachDate, DateTime(2025, 3, 16));
    expect(scheduler.last.single.fireMoment, DateTime(2025, 3, 16, 9, 0));

    // EN: Reload from storage through a fresh repository — the alert survives.
    // FR: Recharger depuis le stockage via un dépôt neuf — l'alerte survit.
    final reloaded = AlertRepository(
      await openStorage(await SharedPreferences.getInstance()),
      tripRepo,
      now: () => fixedNow,
    );
    expect(reloaded.alertCount, 1);
    expect(reloaded.alerts.single.thresholdDays, 75);
  });

  test('lead days shift the scheduled fire moment earlier', () async {
    final (alertRepo, tripRepo, scheduler) = await build();

    await tripRepo.addTrip(
      Trip.create(
        arrivalDate: DateTime(2025, 2, 1),
        departureDate: DateTime(2025, 4, 30),
        status: TripStatus.planned,
      ),
    );

    // EN: 10-day target inside the planned trip: reached Feb 10. With a 2-day,
    //     3-hour lead at 09:00, the notification fires Feb 8 at 06:00.
    // FR: Cible de 10 jours dans le séjour planifié : atteinte le 10 fév. Avec
    //     un préavis de 2 jours et 3 heures à 9 h, la notification part le
    //     8 fév. à 6 h.
    await alertRepo.addAlert(
      DayAlert.create(
        thresholdDays: 10,
        windowDays: 365,
        hour: 9,
        minute: 0,
        leadDays: 2,
        leadHours: 3,
      ),
    );

    expect(scheduler.last.single.reachDate, DateTime(2025, 2, 10));
    expect(scheduler.last.single.fireMoment, DateTime(2025, 2, 8, 6, 0));
  });

  test('disabled alerts and unreachable targets are not scheduled', () async {
    final (alertRepo, tripRepo, scheduler) = await build();

    await tripRepo.addTrip(
      Trip.create(
        arrivalDate: DateTime(2025, 2, 1),
        departureDate: DateTime(2025, 2, 5),
        status: TripStatus.planned,
      ),
    );

    // EN: Disabled alert — kept, never scheduled.
    // FR: Alerte désactivée — conservée, jamais planifiée.
    await alertRepo.addAlert(
      DayAlert.create(
        thresholdDays: 3,
        windowDays: 365,
        hour: 9,
        minute: 0,
        enabled: false,
      ),
    );
    // EN: Enabled but unreachable (only 5 days of trips exist).
    // FR: Active mais inatteignable (seulement 5 jours de séjours existent).
    await alertRepo.addAlert(
      DayAlert.create(
        thresholdDays: 100,
        windowDays: 365,
        hour: 9,
        minute: 0,
      ),
    );

    expect(alertRepo.alertCount, 2);
    expect(scheduler.last, isEmpty);
  });

  test('a trip change triggers rescheduling without touching alert storage',
      () async {
    final (alertRepo, tripRepo, scheduler) = await build();

    await alertRepo.addAlert(
      DayAlert.create(
        thresholdDays: 5,
        windowDays: 365,
        hour: 9,
        minute: 0,
      ),
    );
    // EN: No trips yet — nothing schedulable.
    // FR: Aucun séjour encore — rien à planifier.
    expect(scheduler.last, isEmpty);

    final callsBefore = scheduler.calls.length;
    await tripRepo.addTrip(
      Trip.create(
        arrivalDate: DateTime(2025, 3, 1),
        departureDate: DateTime(2025, 3, 31),
        status: TripStatus.planned,
      ),
    );
    // EN: Listener fired: one more reschedule, now with a projected date —
    //     5th day of the March trip is Mar 5.
    // FR: Listener déclenché : une replanification de plus, maintenant avec une
    //     date projetée — le 5e jour du séjour de mars est le 5 mars.
    expect(scheduler.calls.length, greaterThan(callsBefore));
    expect(scheduler.last.single.reachDate, DateTime(2025, 3, 5));
  });

  // EN: FR-10 — the since-last-visit alert projects from the last ACTUAL departure
  //     plus the elapsed-days target, and ignores planned trips entirely.
  // FR: FR-10 — l'alerte « depuis le dernier séjour » projette à partir du dernier
  //     départ RÉEL plus la cible de jours écoulés, et ignore complètement les
  //     séjours planifiés.
  test('since-last-visit projects last actual departure + threshold days',
      () async {
    final (alertRepo, tripRepo, scheduler) = await build();

    await tripRepo.addTrip(
      Trip.create(
        arrivalDate: DateTime(2024, 12, 1),
        departureDate: DateTime(2024, 12, 31),
        status: TripStatus.actual,
      ),
    );
    // EN: A later PLANNED trip must NOT be treated as the last visit.
    // FR: Un séjour PLANIFIÉ ultérieur ne doit PAS compter comme le dernier séjour.
    await tripRepo.addTrip(
      Trip.create(
        arrivalDate: DateTime(2025, 6, 1),
        departureDate: DateTime(2025, 6, 30),
        status: TripStatus.planned,
      ),
    );

    await alertRepo.addAlert(
      DayAlert.create(
        thresholdDays: 30,
        windowDays: 30,
        hour: 9,
        minute: 0,
        kind: AlertKind.sinceLastVisit,
      ),
    );

    // EN: 2024-12-31 + 30 days = 2025-01-30 (future vs the fixed now).
    // FR: 2024-12-31 + 30 jours = 2025-01-30 (futur par rapport au maintenant fixe).
    expect(scheduler.last, hasLength(1));
    expect(scheduler.last.single.reachDate, DateTime(2025, 1, 30));
    expect(scheduler.last.single.fireMoment, DateTime(2025, 1, 30, 9, 0));
  });

  test('since-last-visit with no actual trip is not scheduled', () async {
    final (alertRepo, tripRepo, scheduler) = await build();

    // EN: Only a planned trip exists — there is no actual visit to measure from.
    // FR: Seul un séjour planifié existe — aucun séjour réel comme point de départ.
    await tripRepo.addTrip(
      Trip.create(
        arrivalDate: DateTime(2025, 3, 1),
        departureDate: DateTime(2025, 3, 31),
        status: TripStatus.planned,
      ),
    );
    await alertRepo.addAlert(
      DayAlert.create(
        thresholdDays: 30,
        windowDays: 30,
        hour: 9,
        minute: 0,
        kind: AlertKind.sinceLastVisit,
      ),
    );

    expect(alertRepo.alertCount, 1);
    expect(scheduler.last, isEmpty);
    expect(alertRepo.projectedReachDate(alertRepo.alerts.single), isNull);
  });

  // ---------------------------------------------------------------------------
  // EN: Delivery rules — once per crossing, refreshed, serialised, failure-proof.
  // FR: Règles de livraison — une fois par franchissement, rafraîchie, sérialisée,
  //     à l'épreuve des pannes.
  // ---------------------------------------------------------------------------

  group('delivery', () {
    Future<(StorageService, TripRepository)> data() async {
      SharedPreferences.setMockInitialValues({});
      final s = await openStorage(await SharedPreferences.getInstance());
      return (s, TripRepository(s, now: () => DateTime(2026, 12, 31)));
    }

    Trip trip(DateTime a, DateTime? d, [TripStatus s = TripStatus.actual]) =>
        Trip.create(arrivalDate: a, departureDate: d, status: s);

    DayAlert target(int days, {int window = 365}) => DayAlert.create(
          thresholdDays: days,
          windowDays: window,
          hour: 9,
          minute: 0,
        );

    AlertRepository at(StorageService s, TripRepository t, DateTime now) {
      final r = AlertRepository(s, t, now: () => now);
      addTearDown(r.dispose);
      return r;
    }

    test('a target fires on its crossing day and never again while reached',
        () async {
      final (s, t) = await data();
      await t.addTrip(trip(DateTime(2026, 1, 1), DateTime(2026, 3, 31)));
      await s.saveAlerts([target(75)]);
      final crossing = at(s, t, DateTime(2026, 3, 16, 8));
      expect(
        crossing.computeSchedule().single.fireMoment,
        DateTime(2026, 3, 16, 9),
      );
      for (final day in [17, 18, 31]) {
        final later = at(s, t, DateTime(2026, 3, day, 8));
        expect(later.computeSchedule(), isEmpty);
        expect(later.isReached(later.alerts.single), isTrue);
      }
    });

    test('it fires again after dropping below and crossing anew', () async {
      final (s, t) = await data();
      await t.addTrip(trip(DateTime(2026, 1, 1), DateTime(2026, 1, 10)));
      await t.addTrip(
        trip(
          DateTime(2026, 3, 1),
          DateTime(2026, 3, 20),
          TripStatus.planned,
        ),
      );
      await s.saveAlerts([target(10, window: 30)]);
      final r = at(s, t, DateTime(2026, 1, 15, 8));
      expect(r.isReached(r.alerts.single), isTrue);
      expect(r.computeSchedule().single.reachDate, DateTime(2026, 3, 10));
    });

    test('an in-progress stay projects the same date every day', () async {
      final (s, t) = await data();
      await t.addTrip(trip(DateTime(2026, 11, 1), null));
      await s.saveAlerts([target(30)]);
      for (final day in [5, 20, 29]) {
        final r = at(s, t, DateTime(2026, 11, day, 8));
        expect(r.computeSchedule().single.reachDate, DateTime(2026, 11, 30));
        expect(r.isReached(r.alerts.single), isFalse);
      }
    });

    test('since-last-visit reports reached once its date has passed', () async {
      final (s, t) = await data();
      await t.addTrip(trip(DateTime(2026, 1, 1), DateTime(2026, 1, 10)));
      final alert = DayAlert.create(
        thresholdDays: 30,
        windowDays: 30,
        hour: 9,
        minute: 0,
        kind: AlertKind.sinceLastVisit,
      );
      expect(at(s, t, DateTime(2026, 2, 1)).isReached(alert), isFalse);
      expect(at(s, t, DateTime(2026, 3, 1)).isReached(alert), isTrue);
    });

    // EN: Issue #42: a plan nobody confirmed is not a recorded day. It may move a
    //     forecast, which then says so, but never makes a target "reached".
    // FR: Issue n° 42 : un projet que personne n'a confirmé n'est pas un jour
    //     consigné. Il peut déplacer une projection, qui le dit alors, mais ne rend
    //     jamais une cible « atteinte ».
    for (final (name, change) in <(String, DayAlert Function(DayAlert))>[
      ('any part of the day', (a) => a),
      (
        'end of day',
        (a) => a.copyWith(convention: CountingConvention.endOfDay),
      ),
      ('days worked', (a) => a.copyWith(measure: AlertMeasure.worked)),
    ]) {
      test('an unconfirmed plan never makes a target reached: $name', () async {
        final (s, t) = await data();
        DayVisit visit(TripStatus status) => DayVisit.create(
              date: DateTime(2026, 6, 9),
              place: Place.unitedStates,
              status: status,
              worked: true,
            );
        // EN: A planned day visit has no night, so end of day needs a stay.
        // FR: Une visite d'un jour n'a pas de nuit ; la fin de journée demande
        //     donc un séjour.
        Trip stay(TripStatus status) => Trip.create(
              arrivalDate: DateTime(2026, 6, 9),
              departureDate: DateTime(2026, 6, 10),
              status: status,
            );
        final night = name == 'end of day';
        final alert = change(target(1));
        if (night) {
          await t.addTrip(stay(TripStatus.planned));
        } else {
          await t.addVisit(visit(TripStatus.planned));
        }
        final now = DateTime(2026, 6, 10, 8);
        final before = at(s, t, now).statusOf(alert);
        expect(before.reached, isFalse);
        expect(before.reachedOnlyWithPlans, isTrue);
        expect(before.unconfirmedDays, greaterThan(0));

        if (night) {
          await t.addTrip(stay(TripStatus.actual));
        } else {
          await t.addVisit(visit(TripStatus.actual));
        }
        final after = at(s, t, now).statusOf(alert);
        expect(after.reached, isTrue);
        expect(after.reachedOnlyWithPlans, isFalse);
      });
    }

    test('a forecast says when it depends on plans', () async {
      final (s, t) = await data();
      await t.addTrip(trip(DateTime(2026, 1, 1), DateTime(2026, 1, 10)));
      await t.addTrip(
        trip(DateTime(2026, 9, 1), DateTime(2026, 9, 30), TripStatus.planned),
      );
      await s.saveAlerts([target(20)]);
      final planned = at(s, t, DateTime(2026, 6, 1, 8));
      final status = planned.statusOf(planned.alerts.single);
      expect(status.reachDate, DateTime(2026, 9, 10));
      expect(status.countsPlans, isTrue);
      expect(status.unconfirmedDays, 0);
      expect(planned.computeSchedule().single.countsPlans, isTrue);
    });

    test('a forecast on recorded days alone does not mention plans', () async {
      final (s, t) = await data();
      await t.addTrip(trip(DateTime(2026, 11, 1), null));
      await s.saveAlerts([target(30)]);
      final r = at(s, t, DateTime(2026, 11, 5, 8));
      expect(r.statusOf(r.alerts.single).countsPlans, isFalse);
      expect(r.computeSchedule().single.countsPlans, isFalse);
    });

    test('an unconfirmed plan does not cancel the reminder of the recorded day',
        () async {
      final (s, t) = await data();
      await t.addTrip(
        trip(DateTime(2026, 9, 1), DateTime(2026, 9, 30), TripStatus.planned),
      );
      await t.addTrip(trip(DateTime(2026, 11, 1), null));
      await s.saveAlerts([target(30)]);
      final r = at(s, t, DateTime(2026, 11, 5, 8));
      final status = r.statusOf(r.alerts.single);
      expect(status.reached, isFalse);
      expect(status.reachedOnlyWithPlans, isTrue);
      expect(status.unconfirmedDays, 30);
      expect(status.reachDate, DateTime(2026, 11, 30));
      expect(r.computeSchedule().single.reachDate, DateTime(2026, 11, 30));
    });

    test('a plan reaching the target today keeps the reminder of today',
        () async {
      final (s, t) = await data();
      await t.addTrip(
        trip(DateTime(2026, 6, 1), DateTime(2026, 6, 30), TripStatus.planned),
      );
      await s.saveAlerts([target(10)]);
      final r = at(s, t, DateTime(2026, 6, 10, 8));
      expect(r.computeSchedule().single.fireMoment, DateTime(2026, 6, 10, 9));
      expect(r.computeSchedule().single.countsPlans, isTrue);
    });

    test('refresh re-sends the schedule without any data change', () async {
      final (s, t) = await data();
      await t.addTrip(trip(DateTime(2026, 11, 1), null));
      await s.saveAlerts([target(30)]);
      final scheduler = RecordingScheduler();
      final r = AlertRepository(
        s,
        t,
        scheduler: scheduler,
        now: () => DateTime(2026, 11, 5),
      );
      addTearDown(r.dispose);
      await r.refresh();
      expect(scheduler.last, hasLength(1));
    });

    test('overlapping refreshes never interleave and the last data wins',
        () async {
      final (s, t) = await data();
      final scheduler = _SlowScheduler();
      final r = AlertRepository(
        s,
        t,
        scheduler: scheduler,
        now: () => DateTime(2026, 11, 5),
      );
      addTearDown(r.dispose);
      await s.saveAlerts([target(30)]);
      final first = r.refresh();
      await t.addTrip(trip(DateTime(2026, 11, 1), null));
      final add = r.addAlert(target(10));
      await Future.wait([first, add, r.refresh()]);
      expect(scheduler.maxConcurrent, 1);
      expect(scheduler.last, hasLength(1));
    });

    test('a scheduling failure does not lose or block the alert', () async {
      final (s, t) = await data();
      final r = AlertRepository(s, t, scheduler: _BrokenScheduler());
      addTearDown(r.dispose);
      await r.addAlert(target(30));
      expect(r.alertCount, 1);
      expect(s.loadAlerts(), hasLength(1));
    });
  });

  // EN: R2, issue #40: each alert says whether its reminder will arrive.
  // FR: R2, issue n° 40 : chaque alerte dit si son rappel arrivera.
  group('reminder status', () {
    // EN: The planned stay starts on Feb 1, so a 10-day target is reached on Feb 10.
    // FR: Le séjour planifié commence le 1er fév. ; une cible de 10 jours est donc
    //     atteinte le 10 fév.
    Future<(AlertRepository, RecordingScheduler, DayAlert)> withAlert({
      int leadDays = 0,
      int thresholdDays = 10,
      bool enabled = true,
      ScheduleReport Function(List<ScheduledAlert>)? answer,
    }) async {
      final (alerts, trips, scheduler) = await build();
      if (answer != null) scheduler.answer = answer;
      await trips.addTrip(
        Trip.create(
          arrivalDate: DateTime(2025, 2, 1),
          departureDate: DateTime(2025, 2, 28),
          status: TripStatus.planned,
        ),
      );
      final alert = DayAlert.create(
        thresholdDays: thresholdDays,
        windowDays: 365,
        hour: 9,
        minute: 0,
        leadDays: leadDays,
      ).copyWith(enabled: enabled);
      await alerts.addAlert(alert);
      return (alerts, scheduler, alert);
    }

    test('passes on what the phone did', () async {
      for (final d in [
        ReminderDelivery.scheduled,
        ReminderDelivery.failed,
        ReminderDelivery.waiting,
      ]) {
        final (alerts, _, alert) =
            await withAlert(answer: (s) => ScheduleReport.all(s, d));
        expect(alerts.deliveryOf(alert), d);
      }
    });

    test('nothing is said before the phone answers, or of an inactive alert',
        () async {
      final (alerts, _, alert) = await withAlert(enabled: false);
      expect(alerts.deliveryOf(alert), isNull);
      final unasked = AlertRepository(
        await openStorage(await SharedPreferences.getInstance()),
        TripRepository(
          await openStorage(await SharedPreferences.getInstance()),
        ),
        now: () => fixedNow,
      );
      expect(
        unasked.deliveryOf(alert.copyWith(enabled: true)),
        isNull,
      );
    });

    test('a blocked phone is reported even with no date to remind of',
        () async {
      ScheduleReport off(List<ScheduledAlert> s) =>
          ScheduleReport.all(s, ReminderDelivery.scheduled, blocked: true);
      final (dated, _, a) = await withAlert(answer: off);
      expect(dated.deliveryOf(a), ReminderDelivery.blocked);
      final (undated, _, b) = await withAlert(answer: off, thresholdDays: 300);
      expect(undated.projectedReachDate(b), isNull);
      expect(undated.deliveryOf(b), ReminderDelivery.blocked);
      final (allowed, _, c) = await withAlert(thresholdDays: 300);
      expect(allowed.deliveryOf(c), isNull);
    });

    test('a delivery time already behind us is said', () async {
      final (alerts, scheduler, alert) = await withAlert(leadDays: 40);
      expect(scheduler.last, isEmpty);
      expect(alerts.projectedReachDate(alert), DateTime(2025, 2, 10));
      expect(alerts.deliveryOf(alert), ReminderDelivery.passed);
    });

    test('a scheduler that breaks counts as a failure', () async {
      final (alerts, _, alert) =
          await withAlert(answer: (_) => throw StateError('no stack'));
      expect(alerts.deliveryOf(alert), ReminderDelivery.failed);
    });

    test('coming back from the settings updates the screen', () async {
      var blocked = true;
      final (alerts, _, alert) = await withAlert(
        answer: (s) => ScheduleReport.all(
          s,
          ReminderDelivery.scheduled,
          blocked: blocked,
        ),
      );
      var told = 0;
      alerts.addListener(() => told++);
      blocked = false;
      await alerts.refresh();
      expect(told, greaterThan(0));
      expect(alerts.deliveryOf(alert), ReminderDelivery.scheduled);
    });

    test('a pass that ends after disposal is harmless', () async {
      final (alerts, _, _) = await withAlert();
      final pass = alerts.refresh();
      alerts.dispose();
      await pass;
    });
  });
}

class _SlowScheduler extends RecordingScheduler {
  int _running = 0;
  int maxConcurrent = 0;

  @override
  Future<ScheduleReport> reschedule(List<ScheduledAlert> schedule) async {
    _running++;
    if (_running > maxConcurrent) maxConcurrent = _running;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final report = await super.reschedule(schedule);
    _running--;
    return report;
  }
}

class _BrokenScheduler extends RecordingScheduler {
  @override
  Future<ScheduleReport> reschedule(List<ScheduledAlert> schedule) =>
      throw StateError('no notification stack');
}
