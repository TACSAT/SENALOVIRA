// EN: Widget tests for the export screen (section 11): the scope starts on
//     "all places" when there is more than one country, the preview follows
//     the scope (EXP-6), and the work opt-in is off every time the screen
//     opens (WRK-8).
// FR: Tests d'interface de l'écran d'export (section 11) : la portée commence
//     sur « tous les lieux » quand il y a plus d'un pays, l'aperçu suit la
//     portée (EXP-6), et l'option travail est désactivée à chaque ouverture de
//     l'écran (WRK-8).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snowbird_in_usa_tracker/l10n/app_localizations.dart';
import 'package:snowbird_in_usa_tracker/logic/export_contents.dart';
import 'package:snowbird_in_usa_tracker/models/place.dart';
import 'package:snowbird_in_usa_tracker/models/trip.dart';
import 'package:snowbird_in_usa_tracker/screens/export_screen.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:snowbird_in_usa_tracker/state/presence_settings.dart';
import 'package:snowbird_in_usa_tracker/state/trip_repository.dart';

import '../support/test_storage.dart';

Future<void> _start(
  WidgetTester tester, {
  required bool work,
  DeliverExport? deliver,
  Locale locale = const Locale('en'),
  Size size = const Size(800, 2400),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearAllTestValues);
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
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: deliver == null
          ? const ExportScreen()
          : ExportScreen(deliver: deliver),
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

  // EN: R9, issue #43: a failure is told in plain words, stays on screen, and offers a way
  //     on. The errors here carry the kind of text users used to be shown.
  // FR: R9, issue n° 43 : un échec est dit en mots simples, reste à l'écran et propose une
  //     suite. Les erreurs ici portent le genre de texte qui était montré.
  group('a failed export', () {
    const secret = 'Bad state: /var/mobile/snowbird-export';
    Exception full() => const FileSystemException(
          'writeFrom failed',
          '/var/mobile/snowbird-export',
          OSError('No space left on device', 28),
        );

    for (final code in ['en', 'fr', 'es']) {
      testWidgets('$code: is told in full, without its technical text',
          (tester) async {
        final s = lookupAppLocalizations(Locale(code));
        for (final (error, message) in [
          (StateError(secret), s.exportFailed),
          (full(), s.exportFailedStorage),
        ]) {
          await _start(
            tester,
            work: false,
            locale: Locale(code),
            size: const Size(320, 568),
            textScale: 3.1,
            deliver: (r, f, {required strings, required origin}) async =>
                throw error,
          );
          final share = find.widgetWithText(FilledButton, s.exportShare);
          await tester.scrollUntilVisible(
            share,
            300,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.ensureVisible(share);
          await tester.pumpAndSettle();
          await tester.tap(share);
          await tester.pumpAndSettle();
          expect(find.textContaining(message), findsOneWidget);
          expect(find.textContaining(s.exportFailedPlainText), findsOneWidget);
          expect(find.textContaining('snowbird-export'), findsNothing);
          expect(find.text(s.exportRetry), findsOneWidget);
          // EN: The last button is on screen without the user having to look for it.
          // FR: Le dernier bouton est à l'écran sans que l'utilisateur ait à le chercher.
          expect(
            find.text(s.exportSharePlainText).hitTestable(),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
      });
    }

    testWidgets('can be tried again, and a success clears the message',
        (tester) async {
      final handle = tester.ensureSemantics();
      final asked = <ExportFormat>[];
      await _start(
        tester,
        work: false,
        deliver: (r, f, {required strings, required origin}) async {
          asked.add(f);
          expect(origin.width, greaterThan(1));
          if (asked.length < 2) throw StateError(secret);
        },
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Share'));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.textContaining('did not work')),
        isSemantics(isLiveRegion: true),
      );
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(asked, [ExportFormat.pdf, ExportFormat.pdf]);
      expect(find.textContaining('did not work'), findsNothing);
      handle.dispose();
    });

    for (final (label, format) in [
      ('PDF document', ExportFormat.pdf),
      ('Image (PNG)', ExportFormat.image),
      ('Print', ExportFormat.print),
      ('Plain text (for screen readers)', ExportFormat.text),
      ('Spreadsheet (CSV)', ExportFormat.csv),
      ('Day-by-day ledger (CSV)', ExportFormat.ledger),
    ]) {
      final standIn = {ExportFormat.pdf, ExportFormat.image, ExportFormat.print}
          .contains(format);
      testWidgets(
          '$label: plain text is ${standIn ? 'offered' : 'not offered'}',
          (tester) async {
        final asked = <ExportFormat>[];
        await _start(
          tester,
          work: false,
          deliver: (r, f, {required strings, required origin}) async {
            asked.add(f);
            if (f == format) throw StateError(secret);
          },
        );
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(FilledButton));
        await tester.pumpAndSettle();
        expect(find.text('Try again'), findsOneWidget);
        final plain = find.text('Share as plain text');
        if (!standIn) {
          expect(plain, findsNothing);
          return;
        }
        await tester.tap(plain);
        await tester.pumpAndSettle();
        expect(asked, [format, ExportFormat.text]);
        expect(find.text('Try again'), findsNothing);
      });
    }

    testWidgets('is forgotten once a choice changes', (tester) async {
      await _start(
        tester,
        work: false,
        deliver: (r, f, {required strings, required origin}) async =>
            throw StateError(secret),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Share'));
      await tester.pumpAndSettle();
      expect(find.text('Try again'), findsOneWidget);
      await tester.tap(find.text('Canada only'));
      await tester.pumpAndSettle();
      expect(find.text('Try again'), findsNothing);
    });
  });
}
