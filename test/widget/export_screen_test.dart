// EN: Widget tests for the export screen (section 11): the scope starts on
//     "all places" when there is more than one country, the preview follows
//     the scope (EXP-6), and the work opt-in is off every time the screen
//     opens (WRK-8).
// FR: Tests d'interface de l'écran d'export (section 11) : la portée commence
//     sur « tous les lieux » quand il y a plus d'un pays, l'aperçu suit la
//     portée (EXP-6), et l'option travail est désactivée à chaque ouverture de
//     l'écran (WRK-8).

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snowbird_in_usa_tracker/l10n/app_localizations.dart';
import 'package:snowbird_in_usa_tracker/models/place.dart';
import 'package:snowbird_in_usa_tracker/models/trip.dart';
import 'package:snowbird_in_usa_tracker/screens/export_screen.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:snowbird_in_usa_tracker/state/presence_settings.dart';
import 'package:snowbird_in_usa_tracker/state/trip_repository.dart';

import '../support/test_storage.dart';

Future<void> _start(WidgetTester tester, {required bool work}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({
    'snowbird.settings.workEnabled.v1': work,
  });
  final storage = await openStorage(await SharedPreferences.getInstance());
  final trips = TripRepository(storage);
  for (final (code, a, d, notes) in [
    ('US-FL', DateTime(2026, 1, 5), DateTime(2026, 3, 31), null),
    ('CA-ON', DateTime(2026, 3, 31), DateTime(2026, 6, 1), 'Job'),
  ]) {
    await trips.addTrip(
      Trip.create(
        arrivalDate: a,
        departureDate: d,
        status: TripStatus.actual,
        place: Place.parse(code),
        notes: notes,
      ),
    );
  }
  final app = MultiProvider(
    providers: [
      Provider<StorageService>.value(value: storage),
      ChangeNotifierProvider<TripRepository>.value(value: trips),
      ChangeNotifierProvider.value(value: PresenceSettings(storage)),
    ],
    child: const MaterialApp(
      localizationsDelegates: [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: ExportScreen(),
    ),
  );
  // EN: A fresh screen each time, as opening it from the list would be.
  // FR: Un écran neuf à chaque fois, comme son ouverture depuis la liste.
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the preview follows the scope', (tester) async {
    await _start(tester, work: false);
    expect(find.text('Places: Canada, United States'), findsOneWidget);
    expect(find.text('2 stays'), findsOneWidget);
    expect(find.text('Notes from 1 stay'), findsOneWidget);
    expect(find.text('Add days worked to this export'), findsNothing);

    await tester.tap(find.text('United States only'));
    await tester.pumpAndSettle();
    expect(find.text('Places: United States'), findsOneWidget);
    expect(find.text('1 stay'), findsOneWidget);
    expect(
      find.text('No notes'),
      findsOneWidget,
      reason: 'the note is Canadian',
    );

    await tester.tap(find.text('Canada only'));
    await tester.pumpAndSettle();
    expect(find.text('Places: Canada'), findsOneWidget);
  });

  testWidgets('days worked are off each time, and the preview says so',
      (tester) async {
    await _start(tester, work: true);
    expect(find.text('Days worked: not included'), findsOneWidget);
    await tester.tap(find.text('Add days worked to this export'));
    await tester.pumpAndSettle();
    expect(find.text('Days worked: included'), findsOneWidget);

    await _start(tester, work: true);
    expect(
      find.text('Days worked: not included'),
      findsOneWidget,
      reason: 'never remembered',
    );
  });

  // EN: Issue #43: the preview is of the chosen file, whatever is changed around it.
  // FR: Issue n° 43 : l'aperçu est celui du fichier choisi, quoi qu'on change autour.
  testWidgets('the preview follows the format', (tester) async {
    await _start(tester, work: true);
    final year = DateTime.now().year;
    expect(
      find.text('Dates: January 5, 2026 to June 1, 2026'),
      findsOneWidget,
    );

    await tester.tap(find.text('Day-by-day ledger (CSV)'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Every date from January 1, ${year - 2} to '),
      findsOneWidget,
    );
    expect(find.textContaining('Dates: '), findsNothing);
    expect(find.text('Notes from 1 stay'), findsNothing);
    expect(find.textContaining('Not included: planned stays'), findsOneWidget);
    expect(find.text('Places: Canada, United States'), findsOneWidget);
    expect(find.text('Days worked: not included'), findsOneWidget);

    // EN: Still the ledger's preview after the scope and the work choice change.
    // FR: Toujours l'aperçu du registre après un changement de portée et de travail.
    await tester.tap(find.text('United States only'));
    await tester.tap(find.text('Add days worked to this export'));
    await tester.pumpAndSettle();
    expect(find.text('Places: United States'), findsOneWidget);
    expect(find.text('Days worked: included'), findsOneWidget);
    expect(find.textContaining('Every date from'), findsOneWidget);

    await tester.tap(find.text('Spreadsheet (CSV)'));
    await tester.pumpAndSettle();
    expect(find.text('1 stay'), findsOneWidget);
    expect(find.textContaining('Every date from'), findsNothing);
  });

  testWidgets('choosing a format sends nothing; the button names the action',
      (tester) async {
    await _start(tester, work: false);
    expect(find.widgetWithText(FilledButton, 'Share'), findsOneWidget);
    await tester.tap(find.text('Print'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Print'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Share'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
