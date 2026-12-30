// EN: Correcting, confirming and deleting a day visit (R11, R4, issue #42): one record
//     throughout, the original kept when the device refuses, reminders refreshed, and
//     two separate items for a screen reader in the three languages.
// FR: Corriger, confirmer et supprimer une visite d'un jour (R11, R4, issue n° 42) : un
//     seul enregistrement du début à la fin, l'original gardé quand l'appareil refuse,
//     les rappels mis à jour, et deux éléments distincts pour un lecteur d'écran dans
//     les trois langues.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snowbird_in_usa_tracker/app.dart';
import 'package:snowbird_in_usa_tracker/l10n/app_localizations.dart';
import 'package:snowbird_in_usa_tracker/models/day_alert.dart';
import 'package:snowbird_in_usa_tracker/models/day_visit.dart';
import 'package:snowbird_in_usa_tracker/models/place.dart';
import 'package:snowbird_in_usa_tracker/models/trip.dart';
import 'package:snowbird_in_usa_tracker/screens/place_names.dart';
import 'package:snowbird_in_usa_tracker/screens/visits_screen.dart';
import 'package:snowbird_in_usa_tracker/services/alert_scheduler.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:snowbird_in_usa_tracker/state/alert_repository.dart';
import 'package:snowbird_in_usa_tracker/state/presence_settings.dart';
import 'package:snowbird_in_usa_tracker/state/settings_controller.dart';
import 'package:snowbird_in_usa_tracker/state/trip_repository.dart';

class _Scheduler implements AlertScheduler {
  int calls = 0;
  @override
  Future<bool> ensurePermissions() async => true;
  @override
  Future<void> reschedule(List<ScheduledAlert> schedule) async => calls++;
}

class _Storage extends StorageService {
  _Storage(super.prefs);
  bool fail = false;
  @override
  Future<void> saveVisits(List<DayVisit> visits) async {
    if (fail) throw const StorageWriteException();
    return super.saveVisits(visits);
  }
}

class _App {
  late final SharedPreferences prefs;
  late final _Storage storage;
  late final TripRepository trips;
  late final AlertRepository alerts;
  final scheduler = _Scheduler();
}

final _quebec = Place.parse('CA-QC');
final _now = DateTime.now();
DateTime _day(int offset) => DateTime(_now.year, _now.month, _now.day + offset);

Future<_App> _start(
  WidgetTester tester, {
  List<DayVisit> visits = const [],
  String locale = 'en',
  bool work = false,
}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({
    'snowbird.flags.disclaimerAck.v1': true,
    'snowbird.flags.backupReminderShown.v1': true,
    'snowbird.flags.placesNoteShown.v1': true,
    'snowbird.settings.locale.v1': locale,
    'snowbird.settings.workEnabled.v1': work,
  });
  final app = _App()..prefs = await SharedPreferences.getInstance();
  app.storage = _Storage(app.prefs);
  app.trips = TripRepository(app.storage);
  app.alerts =
      AlertRepository(app.storage, app.trips, scheduler: app.scheduler);
  addTearDown(app.alerts.dispose);
  for (final visit in visits) {
    await app.trips.addVisit(visit);
  }
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<StorageService>.value(value: app.storage),
        ChangeNotifierProvider.value(value: SettingsController(app.storage)),
        ChangeNotifierProvider.value(value: app.trips),
        ChangeNotifierProvider.value(value: PresenceSettings(app.storage)),
        ChangeNotifierProvider.value(value: app.alerts),
      ],
      child: const SnowBirdApp(),
    ),
  );
  await tester.pumpAndSettle();
  tester
      .state<NavigatorState>(find.byType(Navigator).first)
      .push(MaterialPageRoute<void>(builder: (_) => const VisitsScreen()))
      .ignore();
  await tester.pumpAndSettle();
  return app;
}

DayVisit _visit({
  int offset = -1,
  TripStatus status = TripStatus.actual,
  bool worked = false,
}) =>
    DayVisit.create(
      date: _day(offset),
      place: _quebec,
      status: status,
      worked: worked,
    );

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting());

  testWidgets('confirming a planned visit keeps one record and its id',
      (tester) async {
    final visit = _visit(status: TripStatus.planned, worked: true);
    final app = await _start(tester, visits: [visit]);
    final alert = DayAlert.create(
      thresholdDays: 1,
      windowDays: 365,
      hour: 9,
      minute: 0,
      place: Place.parse('CA'),
    );
    await app.alerts.addAlert(alert);
    expect(app.alerts.isReached(alert), isFalse);
    final before = app.scheduler.calls;

    await _tap(tester, find.byType(ListTile));
    expect(find.text('Edit day visit'), findsOneWidget);
    await _tap(tester, find.text('Actual'));
    await _tap(tester, find.text('Save'));

    expect(find.text('Edit day visit'), findsNothing);
    final saved = app.trips.visits.single;
    expect(saved.id, visit.id);
    expect(saved.status, TripStatus.actual);
    expect(saved.date, visit.date);
    expect(saved.place, _quebec);
    expect(saved.worked, isTrue, reason: 'hidden, but never lost');
    expect(app.alerts.isReached(alert), isTrue);
    expect(app.scheduler.calls, greaterThan(before));
    expect(
      TripRepository(StorageService(app.prefs)).visits.single.id,
      visit.id,
    );
  });

  testWidgets('the date and the worked mark can be corrected', (tester) async {
    final app = await _start(tester, visits: [_visit()], work: true);
    await _tap(tester, find.byType(ListTile));
    await _tap(tester, find.byType(SwitchListTile));
    await _tap(tester, find.text('Save'));
    expect(app.trips.visits.single.worked, isTrue);
    expect(app.trips.visits.single.date, _day(-1));
  });

  testWidgets('a visit still ahead cannot be marked actual', (tester) async {
    final app = await _start(
      tester,
      visits: [_visit(offset: 3, status: TripStatus.planned)],
    );
    await _tap(tester, find.byType(ListTile));
    await _tap(tester, find.text('Actual'));
    await _tap(tester, find.text('Save'));
    expect(find.text('Edit day visit'), findsOneWidget);
    expect(find.textContaining('cannot start in the future'), findsOneWidget);
    expect(app.trips.visits.single.status, TripStatus.planned);
  });

  testWidgets('a refused write keeps the original and the form',
      (tester) async {
    final visit = _visit(status: TripStatus.planned);
    final app = await _start(tester, visits: [visit]);
    app.storage.fail = true;
    await _tap(tester, find.byType(ListTile));
    await _tap(tester, find.text('Actual'));
    await _tap(tester, find.text('Save'));
    expect(find.text('Edit day visit'), findsOneWidget);
    expect(
      find.text(
        lookupAppLocalizations(const Locale('en')).errorSaveFailed,
      ),
      findsOneWidget,
    );
    expect(app.trips.visits.single.status, TripStatus.planned);
    expect(
      TripRepository(StorageService(app.prefs)).visits.single.status,
      TripStatus.planned,
    );
  });

  testWidgets('deleting asks first and names the visit', (tester) async {
    final app = await _start(tester, visits: [_visit(), _visit(offset: -9)]);
    await _tap(tester, find.byTooltip('Delete day visit').first);
    expect(find.textContaining('Delete the day visit on'), findsOneWidget);
    expect(find.textContaining('Quebec'), findsWidgets);
    await _tap(tester, find.text('Cancel'));
    expect(app.trips.visits, hasLength(2));
    await _tap(tester, find.byTooltip('Delete day visit').first);
    await _tap(tester, find.widgetWithText(FilledButton, 'Delete'));
    expect(app.trips.visits.single.date, _day(-9));
  });

  test('an old visit keeps its date rule; a stale id changes nothing',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final visit = DayVisit.create(date: DateTime(2026, 6, 9), place: _quebec);
    await TripRepository(StorageService(prefs)).addVisit(visit);
    // EN: The phone's clock is now set before the visit: a note on it can still be
    //     corrected, but its date cannot move to another future day.
    // FR: L'horloge du téléphone est maintenant réglée avant la visite : on peut
    //     encore la corriger, mais pas la déplacer à un autre jour futur.
    final repo = TripRepository(
      StorageService(prefs),
      now: () => DateTime(2026, 6, 1),
    );
    await repo.updateVisit(visit.copyWith(worked: true));
    expect(repo.visits.single.worked, isTrue);
    await expectLater(
      repo.updateVisit(visit.copyWith(date: DateTime(2026, 6, 10))),
      throwsA(isA<TripValidationException>()),
    );
    await repo.updateVisit(DayVisit.create(date: _day(0), place: _quebec));
    expect(repo.visits.single.id, visit.id);
    expect(repo.visits.single.date, DateTime(2026, 6, 9));
  });

  for (final code in ['en', 'fr', 'es']) {
    testWidgets('a visit and its delete button are two items: $code',
        (tester) async {
      final handle = tester.ensureSemantics();
      final strings = lookupAppLocalizations(Locale(code));
      await _start(tester, visits: [_visit()], locale: code);
      final row = find.semantics
          .byPredicate(
            (n) =>
                n.label.contains(placeFullName(strings, _quebec)) &&
                n.getSemanticsData().hasAction(SemanticsAction.tap),
          )
          .evaluate()
          .single
          .getSemanticsData();
      expect(row.label, isNot(contains(strings.deleteVisit)));
      expect(row.tooltip, isEmpty);

      final delete = find.semantics
          .byPredicate((n) => n.tooltip == strings.deleteVisit)
          .evaluate()
          .single
          .getSemanticsData();
      expect(delete.hasAction(SemanticsAction.tap), isTrue);
      expect(delete.label, isNot(contains(placeFullName(strings, _quebec))));

      await _tap(tester, find.byType(ListTile));
      expect(find.text(strings.editVisit), findsOneWidget);
      handle.dispose();
    });
  }
}
