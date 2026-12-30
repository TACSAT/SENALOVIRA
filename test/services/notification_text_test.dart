// EN: Notification wording follows the language chosen in the app (FR-20), and falls
//     back safely. The plugin itself needs a device; the wording does not.
// FR: Le libellé des notifications suit la langue choisie dans l'appli (FR-20), avec
//     un repli sûr. Le plugin exige un appareil ; le libellé, non.

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:snowbird_in_usa_tracker/config/app_identity.dart';
import 'package:snowbird_in_usa_tracker/models/day_alert.dart';
import 'package:snowbird_in_usa_tracker/models/place.dart';
import 'package:snowbird_in_usa_tracker/services/alert_scheduler.dart';
import 'package:snowbird_in_usa_tracker/services/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting());

  ScheduledAlert entry({int leadDays = 0}) => ScheduledAlert(
        alert: DayAlert.create(
          thresholdDays: 75,
          windowDays: 365,
          hour: 9,
          minute: 0,
          leadDays: leadDays,
        ),
        reachDate: DateTime(2026, 3, 16),
        fireMoment: DateTime(2026, 3, 16 - leadDays, 9),
      );

  test('the in-app language wins over the phone language', () {
    var chosen = const Locale('fr');
    final service = NotificationService(locale: () => chosen);
    final (_, fr) = service.textFor(entry(leadDays: 3));
    expect(fr, contains('16 mars 2026'));
    chosen = const Locale('es');
    final (_, es) = service.textFor(entry(leadDays: 3));
    expect(es, contains('16 de marzo de 2026'));
    chosen = const Locale('en');
    final (_, en) = service.textFor(entry(leadDays: 3));
    expect(en, contains('March 16, 2026'));
  });

  test('a reminder that rests on plans says so, in every language', () {
    for (final (language, words) in [
      ('en', 'This counts planned days.'),
      ('fr', 'Jours planifiés compris.'),
      ('es', 'Incluye días planeados.'),
    ]) {
      final service = NotificationService(locale: () => Locale(language));
      final plain = entry();
      final planned = ScheduledAlert(
        alert: plain.alert,
        reachDate: plain.reachDate,
        fireMoment: plain.fireMoment,
        countsPlans: true,
      );
      expect(service.textFor(plain).$2, isNot(contains(words)));
      expect(service.textFor(planned).$2, endsWith(words));
    }
  });

  // EN: D2: a hidden reminder is the same whatever the alert, so nothing can leak.
  // FR: D2 : un rappel masqué est le même quelle que soit l'alerte ; rien ne peut fuir.
  test('a hidden reminder reveals nothing, in every language', () {
    final worked = DayAlert.create(
      thresholdDays: 183,
      windowDays: 730,
      hour: 9,
      minute: 0,
      label: 'Ontario coverage',
      place: Place.parse('CA-ON'),
      measure: AlertMeasure.worked,
    );
    final since = DayAlert.create(
      thresholdDays: 1825,
      windowDays: 365,
      hour: 9,
      minute: 0,
      kind: AlertKind.sinceLastVisit,
    );
    for (final language in ['en', 'fr', 'es']) {
      var hidden = true;
      final service = NotificationService(
        locale: () => Locale(language),
        hidden: () => hidden,
      );
      final texts = {
        for (final alert in [worked, since, entry().alert])
          service.textFor(
            ScheduledAlert(
              alert: alert,
              reachDate: DateTime(2026, 3, 16),
              fireMoment: DateTime(2026, 3, 16, 9),
              countsPlans: true,
            ),
          ),
      };
      expect(texts, hasLength(1), reason: language);
      final (title, body) = texts.single;
      expect('$title $body', isNot(matches(RegExp('[0-9]'))));
      expect(body, contains(AppIdentity.name));

      hidden = false;
      expect(service.textFor(entry()).$2, contains('75'));
    }
  });

  test('an unsupported language falls back to English', () {
    final service = NotificationService(locale: () => const Locale('de'));
    final (_, body) = service.textFor(entry(leadDays: 3));
    expect(body, contains('March 16, 2026'));
  });

  test('only the soonest notifications are kept, within the iOS limit', () {
    final many = [
      for (var i = 100; i > 0; i--)
        ScheduledAlert(
          alert: entry().alert,
          reachDate: DateTime(2026, 1, i),
          fireMoment: DateTime(2026, 1, i),
        ),
    ];
    final kept = NotificationService.withinPlatformLimit(many);
    expect(kept.length, lessThanOrEqualTo(64));
    expect(kept.first.fireMoment, DateTime(2026, 1, 1));
  });
}
