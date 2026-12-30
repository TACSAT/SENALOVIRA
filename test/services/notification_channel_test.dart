// EN: What NotificationService actually sends to the platform, checked at the method
//     channel. It guards plugin upgrades, whose API changes are otherwise only seen on
//     a device.
// FR: Ce que NotificationService envoie réellement à la plateforme, vérifié au canal de
//     méthodes. Protège les mises à jour du plugin, dont les changements ne se verraient
//     autrement que sur un appareil.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snowbird_in_usa_tracker/models/day_alert.dart';
import 'package:snowbird_in_usa_tracker/services/alert_scheduler.dart';
import 'package:snowbird_in_usa_tracker/services/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  const zoneChannel = MethodChannel('flutter_timezone');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  var zone = 'America/Toronto';
  var refuseFirst = false;

  // EN: A small stand-in for the phone: what it holds, what its settings allow, and the
  //     two ways it refuses a reminder, with an error or, as iOS does through this
  //     plugin, without a word.
  // FR: Un petit substitut du téléphone : ce qu'il détient, ce que ses réglages
  //     permettent, et ses deux façons de refuser un rappel, avec une erreur ou, comme
  //     iOS à travers ce plugin, sans rien dire.
  final held = <int, Map<Object?, Object?>>{};
  var enabled = true;
  var channelImportance = 3;
  var refuseSilently = false;
  var listUnavailable = false;

  setUp(() {
    held.clear();
    enabled = true;
    channelImportance = 3;
    refuseSilently = false;
    listUnavailable = false;
    calls.clear();
    zone = 'America/Toronto';
    refuseFirst = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'zonedSchedule' && refuseFirst) {
        refuseFirst = false;
        throw PlatformException(code: 'refused');
      }
      switch (call.method) {
        case 'zonedSchedule':
          final args = call.arguments as Map<Object?, Object?>;
          if (!refuseSilently) held[args['id']! as int] = args;
        case 'cancelAllPendingNotifications':
          held.clear();
        case 'cancel':
          final args = call.arguments;
          held.remove(args is Map ? args['id'] : args);
        case 'pendingNotificationRequests':
          if (listUnavailable) throw PlatformException(code: 'unavailable');
          return [
            for (final n in held.values)
              {
                'id': n['id'],
                'title': n['title'],
                'body': n['body'],
                'payload': n['payload'],
              },
          ];
        case 'areNotificationsEnabled':
          return enabled;
        case 'checkPermissions':
          return {'isEnabled': enabled};
        case 'getNotificationChannels':
          return [
            {
              'id': 'snowbird_user_alerts',
              'name': 'Targets',
              'showBadge': true,
              'importance': channelImportance,
              'bypassDnd': false,
              'playSound': true,
              'enableLights': false,
              'enableVibration': true,
              'ledColor': 0,
              'audioAttributesUsage': 5,
            },
          ];
      }
      return call.method == 'initialize' ||
              call.method == 'requestNotificationsPermission' ||
              call.method == 'requestPermissions'
          ? true
          : null;
    });
    messenger.setMockMethodCallHandler(
      zoneChannel,
      (call) async => {'identifier': zone},
    );
  });

  tearDown(() {
    messenger
      ..setMockMethodCallHandler(channel, null)
      ..setMockMethodCallHandler(zoneChannel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  final fire = DateTime.now().add(const Duration(days: 3));
  ScheduledAlert entry() => ScheduledAlert(
        alert: DayAlert.create(
          thresholdDays: 75,
          windowDays: 365,
          hour: 9,
          minute: 0,
          label: 'Coverage',
        ),
        reachDate: fire,
        fireMoment: fire,
      );

  void use(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    if (platform == TargetPlatform.iOS) {
      IOSFlutterLocalNotificationsPlugin.registerWith();
    } else {
      AndroidFlutterLocalNotificationsPlugin.registerWith();
    }
  }

  List<MethodCall> scheduled() =>
      calls.where((c) => c.method == 'zonedSchedule').toList();

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    test('$platform: pending are replaced, delivered are left alone', () async {
      use(platform);
      final service = NotificationService();
      await service.reschedule([entry()]);
      calls.clear();
      await service.reschedule([entry(), entry()]);
      final names = [for (final c in calls) c.method];
      expect(names, isNot(contains('cancelAll')));
      expect(names, isNot(contains('cancel')));
      expect(held, hasLength(2));
      expect(names.indexOf('cancelAllPendingNotifications'), greaterThan(-1));
      expect(
        names.indexOf('cancelAllPendingNotifications'),
        lessThan(names.indexOf('zonedSchedule')),
      );
      expect(scheduled(), hasLength(2));
      final args = scheduled().first.arguments as Map;
      expect(args['title'], 'Coverage');
      expect(args['timeZoneName'], 'America/Toronto');
      expect(args['id'], isNonNegative);
    });

    test('$platform: starting asks for no permission', () async {
      use(platform);
      await NotificationService().init();
      expect(
        calls.where((c) => c.method.startsWith('request')),
        isEmpty,
      );
      final init = calls.singleWhere((c) => c.method == 'initialize');
      if (platform == TargetPlatform.iOS) {
        final args = init.arguments as Map;
        expect(args['requestAlertPermission'], isFalse);
        expect(args['requestSoundPermission'], isFalse);
        expect(args['requestBadgePermission'], isFalse);
      }
    });

    test('$platform: one refused notification does not stop the next',
        () async {
      use(platform);
      refuseFirst = true;
      await NotificationService().reschedule([entry(), entry()]);
      expect(scheduled(), hasLength(2));
    });

    test('$platform: an update that changes nothing erases nothing', () async {
      use(platform);
      final service = NotificationService();
      final kept = entry();
      await service.reschedule([kept]);
      calls.clear();
      refuseFirst = true;
      final report = await service.reschedule([kept]);
      expect(
        calls.map((c) => c.method).where((m) => m.startsWith('cancel')),
        isEmpty,
      );
      // EN: The update was refused, but the reminder already held is still right.
      // FR: La mise à jour a été refusée, mais le rappel déjà détenu reste juste.
      expect(held, hasLength(1));
      expect(report.byAlertId[kept.alert.id], ReminderDelivery.scheduled);
    });

    test('$platform: a refused change does not leave the old date behind',
        () async {
      use(platform);
      final service = NotificationService();
      final old = entry();
      await service.reschedule([old]);
      refuseFirst = true;
      final report = await service.reschedule([
        ScheduledAlert(
          alert: old.alert,
          reachDate: old.reachDate,
          fireMoment: old.fireMoment.add(const Duration(days: 1)),
        ),
      ]);
      expect(held, isEmpty);
      expect(report.byAlertId[old.alert.id], ReminderDelivery.failed);
    });

    test('$platform: each reminder is reported by itself', () async {
      use(platform);
      refuseFirst = true;
      final first = entry(), second = entry();
      final report = await NotificationService().reschedule([first, second]);
      expect(report.blocked, isFalse);
      expect(report.byAlertId, {
        first.alert.id: ReminderDelivery.failed,
        second.alert.id: ReminderDelivery.scheduled,
      });
    });

    test('$platform: a refusal without an error is still seen', () async {
      use(platform);
      refuseSilently = true;
      final one = entry();
      final report = await NotificationService().reschedule([one]);
      expect(report.byAlertId[one.alert.id], ReminderDelivery.failed);
    });

    test('$platform: without the list, the call result is believed', () async {
      use(platform);
      listUnavailable = true;
      refuseFirst = true;
      final first = entry(), second = entry();
      final report = await NotificationService().reschedule([first, second]);
      expect(report.byAlertId, {
        first.alert.id: ReminderDelivery.failed,
        second.alert.id: ReminderDelivery.scheduled,
      });
    });

    test('$platform: beyond the limit, the latest ones wait', () async {
      use(platform);
      final all = [
        for (var i = 0; i < AlertScheduler.maxPending + 2; i++)
          ScheduledAlert(
            alert: entry().alert,
            reachDate: fire,
            fireMoment: fire.add(Duration(days: i)),
          ),
      ];
      final report =
          await NotificationService().reschedule(all.reversed.toList());
      expect(held, hasLength(AlertScheduler.maxPending));
      expect(
        [for (final e in all) report.byAlertId[e.alert.id]],
        [
          for (var i = 0; i < AlertScheduler.maxPending; i++)
            ReminderDelivery.scheduled,
          ReminderDelivery.waiting,
          ReminderDelivery.waiting,
        ],
      );
    });

    test('$platform: notifications turned off are reported, without a prompt',
        () async {
      use(platform);
      enabled = false;
      final report = await NotificationService().reschedule([]);
      expect(report.blocked, isTrue);
      expect(calls.where((c) => c.method.startsWith('request')), isEmpty);
    });

    test('$platform: permission is requested on demand', () async {
      use(platform);
      expect(await NotificationService().ensurePermissions(), isTrue);
      expect(calls.where((c) => c.method.startsWith('request')), hasLength(1));
    });
  }

  test('Android: the alert channel turned off by itself is a block', () async {
    use(TargetPlatform.android);
    channelImportance = 0;
    final report = await NotificationService().reschedule([entry()]);
    expect(report.blocked, isTrue);
  });

  test('an unknown zone falls back to UTC at the same instant', () async {
    use(TargetPlatform.android);
    zone = 'Nowhere/Invalid';
    await NotificationService().reschedule([entry()]);
    final args = scheduled().single.arguments as Map;
    expect(args['timeZoneName'], contains('UTC'));
    final utc = fire.toUtc();
    expect(
      args['scheduledDateTime'].toString(),
      contains(utc.toIso8601String().substring(0, 19)),
    );
  });

  test('Android uses inexact delivery, so no exact-alarm permission', () async {
    use(TargetPlatform.android);
    await NotificationService().reschedule([entry()]);
    final specifics = (scheduled().single.arguments as Map)['platformSpecifics']
        as Map<Object?, Object?>;
    expect(specifics['scheduleMode'], 'inexactAllowWhileIdle');
  });
}
