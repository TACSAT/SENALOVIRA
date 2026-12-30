// EN: The missing-records warning on every screen that shows figures (R1), and in every
//     exported format. Checked in the three languages on a small phone at large text,
//     and absent when all records were read.
// FR: L'avertissement de données manquantes sur chaque écran qui montre des chiffres
//     (R1), et dans chaque format exporté. Vérifié dans les trois langues sur un petit
//     téléphone en grand texte, et absent quand tout a été lu.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snowbird_in_usa_tracker/app.dart';
import 'package:snowbird_in_usa_tracker/l10n/app_localizations.dart';
import 'package:snowbird_in_usa_tracker/logic/presence_record.dart';
import 'package:snowbird_in_usa_tracker/models/day_alert.dart';
import 'package:snowbird_in_usa_tracker/models/trip.dart';
import 'package:snowbird_in_usa_tracker/screens/alerts_screen.dart';
import 'package:snowbird_in_usa_tracker/screens/explore_screen.dart';
import 'package:snowbird_in_usa_tracker/screens/export_screen.dart';
import 'package:snowbird_in_usa_tracker/services/record_exporter.dart';
import 'package:snowbird_in_usa_tracker/services/record_text.dart';
import 'package:snowbird_in_usa_tracker/services/record_store.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:snowbird_in_usa_tracker/state/alert_repository.dart';
import 'package:snowbird_in_usa_tracker/state/presence_settings.dart';
import 'package:snowbird_in_usa_tracker/state/settings_controller.dart';
import 'package:snowbird_in_usa_tracker/state/trip_repository.dart';

import '../support/test_storage.dart';

const _tripsStore = 'snowbird.trips.v1';

final _good = Trip.create(
  arrivalDate: DateTime(2026, 1, 5),
  departureDate: DateTime(2026, 1, 20),
  status: TripStatus.actual,
);

final _damaged = jsonEncode([
  _good.toJson(),
  {'id': 5},
]);

Future<SharedPreferences> _start(
  WidgetTester tester, {
  required String stored,
  String locale = 'en',
  Size size = const Size(800, 2400),
  double scale = 1,
  bool dismissLaunch = true,
  bool firstLaunch = false,
  bool recovered = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  SharedPreferences.setMockInitialValues({
    'snowbird.flags.disclaimerAck.v1': !firstLaunch,
    'snowbird.flags.backupReminderShown.v1': !firstLaunch,
    'snowbird.flags.placesNoteShown.v1': !firstLaunch,
    'snowbird.settings.locale.v1': locale,
    _tripsStore: stored,
    'snowbird.alerts.v1': jsonEncode([
      DayAlert.create(thresholdDays: 30, windowDays: 365, hour: 9, minute: 0)
          .toJson(),
    ]),
  });
  final prefs = await SharedPreferences.getInstance();
  if (recovered) {
    await openStorage(prefs);
    phoneOf(prefs).recovered = true;
  }
  final storage = await openStorage(prefs);
  final trips = TripRepository(storage);
  final alerts = AlertRepository(storage, trips);
  addTearDown(alerts.dispose);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider.value(value: SettingsController(storage)),
        ChangeNotifierProvider.value(value: trips),
        ChangeNotifierProvider.value(value: PresenceSettings(storage)),
        ChangeNotifierProvider.value(value: alerts),
      ],
      child: const SnowBirdApp(),
    ),
  );
  await tester.pumpAndSettle();
  final launch = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(FilledButton),
  );
  if (dismissLaunch && launch.evaluate().isNotEmpty) {
    await tester.tap(launch);
    await tester.pumpAndSettle();
  }
  return prefs;
}

Future<void> _open(WidgetTester tester, Widget screen) async {
  tester
      .state<NavigatorState>(find.byType(Navigator).first)
      .push(MaterialPageRoute<void>(builder: (_) => screen))
      .ignore();
  await tester.pumpAndSettle();
}

Future<void> _back(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pop();
  await tester.pumpAndSettle();
}

const _screens = [ExploreScreen(), AlertsScreen(), ExportScreen()];

void main() {
  setUpAll(() => initializeDateFormatting());

  for (final code in ['en', 'fr', 'es']) {
    final strings = lookupAppLocalizations(Locale(code));

    testWidgets('every screen with figures warns: $code', (tester) async {
      final handle = tester.ensureSemantics();
      await _start(
        tester,
        stored: _damaged,
        locale: code,
        size: const Size(320, 568),
        scale: 3.1,
      );
      expect(find.text(strings.missingRecordsTitle), findsOneWidget);
      expect(find.text(strings.missingRecordsUnreadable), findsOneWidget);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      for (final screen in _screens) {
        await _open(tester, screen);
        expect(
          find.text(strings.missingRecordsTitle),
          findsOneWidget,
          reason: '$screen',
        );
        expect(tester.takeException(), isNull, reason: '$screen');
        await _back(tester);
      }
      handle.dispose();
    });

    test('every exported format says it may be incomplete: $code', () async {
      PresenceRecord record({required bool incomplete}) => PresenceRecord.build(
            trips: [_good],
            asOf: DateTime(2026, 12, 29),
            incomplete: incomplete,
          );
      final bad = record(incomplete: true);
      final fine = record(incomplete: false);
      String text(PresenceRecord r) =>
          buildRecordText(r, strings: strings, localeName: code);
      expect(text(bad), contains(strings.recordIncomplete));
      expect(text(fine), isNot(contains(strings.recordIncomplete)));
      for (final (marked, plain) in [
        (bad.toCsv(), fine.toCsv()),
        (bad.toLedgerCsv(), fine.toLedgerCsv()),
      ]) {
        expect(marked, contains('This record may be incomplete'));
        expect(plain, isNot(contains('may be incomplete')));
        // EN: Only the notice line differs; no row moves.
        // FR: Seule la ligne d'avis diffère ; aucune ligne ne se décale.
        final a = marked.split('\r\n');
        final b = plain.split('\r\n');
        expect(a.length, b.length);
        expect([
          for (var i = 0; i < a.length; i++)
            if (a[i] != b[i]) i,
        ], [
          1,
        ]);
      }
      Future<int> size(PresenceRecord r) async =>
          (await RecordExporter.buildPdf(
            r,
            strings: strings,
            localeName: code,
          ))
              .length;
      expect(await size(bad), greaterThan(await size(fine)));
    });
  }

  // EN: The launch messages cannot be closed by tapping outside, so their button must
  //     stay on the screen at the largest text on the smallest phone.
  // FR: Les messages de lancement ne se ferment pas d'un toucher à l'extérieur : leur
  //     bouton doit donc rester à l'écran, au plus grand texte sur le plus petit
  //     téléphone.
  for (final code in ['en', 'fr', 'es']) {
    testWidgets('every launch message can be closed at large text: $code',
        (tester) async {
      await _start(
        tester,
        stored: jsonEncode([
          _good.toJson()..remove('place'),
          {'id': 5},
        ]),
        locale: code,
        size: const Size(320, 568),
        scale: 3.1,
        dismissLaunch: false,
        firstLaunch: true,
      );
      final button = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(FilledButton),
      );
      var closed = 0;
      while (button.evaluate().isNotEmpty && closed < 10) {
        expect(tester.takeException(), isNull, reason: 'message $closed');
        expect(button.hitTestable(), findsOneWidget, reason: '$closed');
        await tester.tap(button);
        await tester.pumpAndSettle();
        closed++;
      }
      expect(closed, 4, reason: 'notice, backup, what is new, unreadable');
    });
  }

  testWidgets('nothing is shown when every record was read', (tester) async {
    await _start(tester, stored: jsonEncode([_good.toJson()]));
    expect(
      find.text('Some records are missing from these figures'),
      findsNothing,
    );
    for (final screen in _screens) {
      await _open(tester, screen);
      expect(
        find.text('Some records are missing from these figures'),
        findsNothing,
      );
      expect(find.textContaining('may be incomplete'), findsNothing);
      await _back(tester);
    }
  });

  testWidgets('it stays until the user confirms, then goes everywhere',
      (tester) async {
    final prefs = await _start(tester, stored: _damaged);
    const title = 'Some records are missing from these figures';
    await tester.tap(find.text('I have checked my records'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text(title), findsOneWidget);

    await _open(tester, const ExportScreen());
    expect(
      find.textContaining('This record may be incomplete'),
      findsOneWidget,
    );
    expect(find.text('I have checked my records'), findsNothing);
    await _back(tester);

    await tester.tap(find.text('I have checked my records'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide the warning'));
    await tester.pumpAndSettle();
    expect(find.text(title), findsNothing);
    expect(
      await phoneOf(prefs).store!.readSetAside(RecordKind.stays),
      [_damaged],
    );
    await _open(tester, const ExportScreen());
    expect(find.textContaining('may be incomplete'), findsNothing);
  });

  testWidgets('an empty list still warns, and a newer version cannot be hidden',
      (tester) async {
    await _start(
      tester,
      stored: jsonEncode({'schemaVersion': 999, 'trips': <Object>[]}),
    );
    expect(
      find.text('Some records are missing from these figures'),
      findsOneWidget,
    );
    expect(find.textContaining('newer version of'), findsOneWidget);
    expect(find.text('I have checked my records'), findsNothing);
  });

  testWidgets('after a damaged file, the message and the notice say so',
      (tester) async {
    for (final locale in ['en', 'fr', 'es']) {
      final text =
          lookupAppLocalizations(Locale(locale)).missingRecordsRecovered;
      final prefs = await _start(
        tester,
        stored: '[]',
        locale: locale,
        dismissLaunch: false,
        recovered: true,
      );
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(of: dialog, matching: find.text(text)),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: dialog, matching: find.byType(FilledButton)),
      );
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      phoneOf(prefs).recovered = false;
    }
  });

  testWidgets('a what-if result carries the short warning', (tester) async {
    await _start(tester, stored: _damaged);
    await _open(tester, const ExploreScreen());
    const title = 'Some records are missing from these figures';
    expect(find.text(title), findsOneWidget);
    for (final label in ['Possible arrival', 'Possible departure']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }
    expect(find.text(title), findsNWidgets(2));
  });
}
