// EN: Reminder status against the real phone (R2, issue #40): the unit tests use a
//     stand-in, and only a real system shows what its pending list gives back and how it
//     reports a missing permission.
//
//     Start from a fresh install, where notifications are not allowed yet:
//       flutter test integration_test/reminder_status_test.dart -d <device id>
//     On iPhone the test then asks for provisional permission, which shows no prompt. On
//     Android 13 and later, when it prints GRANT-NOW, run within a minute:
//       adb shell pm grant net.teagarden.senalovira android.permission.POST_NOTIFICATIONS
// FR: L'état des rappels face au vrai téléphone (R2, issue n° 40) : les tests unitaires
//     utilisent un substitut, et seul un vrai système montre ce que redonne sa liste en
//     attente et comment il signale une permission absente.
//
//     Partir d'une installation neuve, où les notifications ne sont pas encore permises
//     (commande ci-dessus). Sur iPhone, le test demande ensuite la permission provisoire,
//     sans invite. Sur Android 13 et plus, quand il affiche GRANT-NOW, lancer la commande
//     adb ci-dessus dans la minute.

import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:snowbird_in_usa_tracker/models/day_alert.dart';
import 'package:snowbird_in_usa_tracker/services/alert_scheduler.dart';
import 'package:snowbird_in_usa_tracker/services/notification_service.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the phone confirms what is scheduled', (tester) async {
    final plugin = FlutterLocalNotificationsPlugin();
    final service = NotificationService();
    final fire = DateTime.now().add(const Duration(days: 30));
    ScheduledAlert entry(int days) => ScheduledAlert(
          alert: DayAlert.create(
            thresholdDays: 10,
            windowDays: 365,
            hour: 9,
            minute: 0,
            label: 'Test $days',
          ),
          reachDate: fire,
          fireMoment: fire.add(Duration(days: days)),
        );
    final first = entry(0), second = entry(1);

    var report = await service.reschedule([first, second]);
    expect(report.blocked, isTrue, reason: 'fresh install, nothing allowed');

    if (Platform.isIOS) {
      await plugin
          .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin>()!
          .requestPermissions(alert: true, provisional: true);
    } else {
      // ignore: avoid_print
      print('GRANT-NOW');
    }
    for (var i = 0; i < 60 && report.blocked; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      report = await service.reschedule([first, second]);
    }
    expect(report.blocked, isFalse);
    expect(report.byAlertId.values.toSet(), {ReminderDelivery.scheduled});

    // EN: The same schedule again, then a moved date: both are confirmed.
    // FR: Le même horaire à nouveau, puis une date déplacée : les deux sont confirmés.
    report = await service.reschedule([first, second]);
    expect(report.byAlertId.values.toSet(), {ReminderDelivery.scheduled});
    final moved = ScheduledAlert(
      alert: first.alert,
      reachDate: fire,
      fireMoment: fire.add(const Duration(days: 5)),
    );
    report = await service.reschedule([moved, second]);
    expect(report.byAlertId.values.toSet(), {ReminderDelivery.scheduled});
    expect(await plugin.pendingNotificationRequests(), hasLength(2));

    // EN: One alert removed: only the other is left.
    // FR: Une alerte retirée : il ne reste que l'autre.
    await service.reschedule([second]);
    final left = await plugin.pendingNotificationRequests();
    expect(left.map((p) => p.title), ['Test 1']);

    // EN: More than the limit: the phone holds exactly 60 and the rest wait.
    // FR: Plus que la limite : le téléphone en détient exactement 60, le reste attend.
    final many = [for (var i = 0; i < 65; i++) entry(i)];
    report = await service.reschedule(many);
    expect(await plugin.pendingNotificationRequests(), hasLength(60));
    expect(
      report.byAlertId.values.where((d) => d == ReminderDelivery.waiting),
      hasLength(5),
    );
    expect(
      report.byAlertId.values.where((d) => d == ReminderDelivery.scheduled),
      hasLength(60),
    );
    await service.reschedule([]);
    expect(await plugin.pendingNotificationRequests(), isEmpty);
  });
}
