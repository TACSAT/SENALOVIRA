// EN: The About screen names the maker and opens the right page for each button, only
//     when tapped and in the app's language.
// FR: L'écran À propos nomme l'auteur et ouvre la bonne page pour chaque bouton,
//     seulement au toucher et dans la langue de l'appli.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:snowbird_in_usa_tracker/config/app_links.dart';
import 'package:snowbird_in_usa_tracker/l10n/app_localizations.dart';
import 'package:snowbird_in_usa_tracker/main.dart'
    show androidLicences, fmdbLicence, fontLicences;
import 'package:snowbird_in_usa_tracker/screens/about_screen.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

class _FakeLauncher extends UrlLauncherPlatform
    with MockPlatformInterfaceMixin {
  final opened = <String>[];
  @override
  LinkDelegate? get linkDelegate => null;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    expect(options.mode, PreferredLaunchMode.externalApplication);
    opened.add(url);
    return true;
  }
}

void main() {
  for (final locale in ['en', 'fr', 'es']) {
    testWidgets('buttons open their pages: $locale', (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final launcher = _FakeLauncher();
      UrlLauncherPlatform.instance = launcher;
      PackageInfo.setMockInitialValues(
        appName: 'x',
        packageName: 'x',
        version: '1.0.0',
        buildNumber: '1',
        buildSignature: '',
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(locale),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const AboutScreen(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('SENALOVIRA'), findsWidgets);
      expect(find.textContaining('teagarden.net'), findsWidgets);
      expect(find.textContaining('SnowBird'), findsNothing);
      expect(launcher.opened, isEmpty);

      final s = lookupAppLocalizations(Locale(locale));
      for (final (label, page) in [
        (s.aboutReport, AppPage.report),
        (s.aboutRequest, AppPage.request),
        (s.aboutStatus, AppPage.status),
        (s.aboutRoadmap, AppPage.roadmap),
        (s.aboutPrivacyPolicy, AppPage.privacy),
      ]) {
        launcher.opened.clear();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(launcher.opened, [AppLinks.page(page, locale).toString()]);
      }
      launcher.opened.clear();
      await tester.tap(find.text(s.aboutSourceButton));
      await tester.pumpAndSettle();
      expect(launcher.opened, [AppLinks.sourceUrl]);
      expect(find.text(s.aboutLinksNote('teagarden.net')), findsOneWidget);

      // EN: The licences open inside the app, never in the browser.
      // FR: Les licences s'ouvrent dans l'appli, jamais dans le navigateur.
      launcher.opened.clear();
      await tester.tap(find.text(s.aboutLicencesButton));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(LicensePage), findsOneWidget);
      expect(launcher.opened, isEmpty);
    });
  }

  test('the PDF fonts bring their licence', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final LicenseEntry entry = await fontLicences().single;
    expect(entry.packages, ['Roboto']);
    expect(
      entry.paragraphs.map((p) => p.text).join(' '),
      contains('Apache License'),
    );
  });

  test('FMDB brings its licence, on the iPhone only', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await fmdbLicence().isEmpty, isTrue);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final entry = await fmdbLicence().single;
    expect(entry.packages, ['FMDB']);
    expect(
      entry.paragraphs.map((p) => p.text).join(' '),
      contains('Flying Meat Inc.'),
    );
  });

  // EN: The versions in the build file and in the licence script must move together.
  // FR: Les versions du fichier de build et du script des licences vont ensemble.
  test('the Google libraries bring their licences, on Android only', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(await androidLicences().isEmpty, isTrue);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final names = (await androidLicences().toList()).expand((e) => e.packages);
    expect(names, contains('Play Core Software Development Kit'));

    final version = RegExp(r'com\.google\.android\.play:age-signals:([\d.]+)')
        .firstMatch(File('android/app/build.gradle.kts').readAsStringSync())!
        .group(1);
    expect(
      File('tools/collect_android_licences.py').readAsStringSync(),
      contains('com.google.android.play/age-signals/$version"'),
    );
  });
}
