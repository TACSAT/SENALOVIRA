// EN: Abstraction between AlertRepository (pure state) and the platform
//     notification plugin. The repository computes WHAT should fire and WHEN
//     (using the pure DayCounter engine) and hands this interface a complete,
//     already-decided schedule. Only the concrete implementation
//     (NotificationService) touches flutter_local_notifications.
//
//     Why the indirection: unit tests can drive AlertRepository with a fake
//     scheduler and assert on the computed schedule without any platform
//     channel, and the scheduling policy stays in testable pure code instead of
//     inside plugin callbacks.
//
// FR: Abstraction entre AlertRepository (état pur) et le plugin de
//     notifications de la plateforme. Le dépôt calcule CE QUI doit partir et
//     QUAND (avec le moteur pur DayCounter) et remet à cette interface un
//     horaire complet, déjà décidé. Seule l'implémentation concrète
//     (NotificationService) touche flutter_local_notifications.
//
//     Pourquoi cette indirection : les tests unitaires peuvent piloter
//     AlertRepository avec un planificateur factice et vérifier l'horaire
//     calculé sans aucun canal de plateforme, et la politique de planification
//     reste dans du code pur testable plutôt que dans des rappels du plugin.

import 'package:snowbird_in_usa_tracker/models/day_alert.dart';

// EN: One fully-resolved notification to schedule: the user's alert, the
//     projected calendar date their target is reached, and the exact local
//     moment the notification should be delivered (reach date adjusted by the
//     user's chosen lead and time of day).
// FR: Une notification entièrement résolue à planifier : l'alerte de
//     l'utilisateur, la date calendaire projetée où sa cible est atteinte, et
//     l'instant local exact où la notification doit être livrée (date
//     d'atteinte ajustée du préavis et de l'heure choisis par l'utilisateur).
class ScheduledAlert {
  final DayAlert alert;
  final DateTime reachDate;
  final DateTime fireMoment;

  // EN: True when the date holds only if planned days happen; the text says so.
  // FR: Vrai quand la date ne tient que si des jours planifiés ont lieu ; le texte
  //     le dit.
  final bool countsPlans;

  const ScheduledAlert({
    required this.alert,
    required this.reachDate,
    required this.fireMoment,
    this.countsPlans = false,
  });
}

// EN: What became of one reminder. Shown under each alert, because a reminder that will
//     not arrive is only useful to know about beforehand (FR-9, FR-19).
// FR: Ce qu'il est advenu d'un rappel. Affiché sous chaque alerte, car savoir qu'un
//     rappel n'arrivera pas n'est utile qu'à l'avance (FR-9, FR-19).
enum ReminderDelivery {
  // EN: The phone holds it and will deliver it.
  // FR: Le téléphone le détient et le livrera.
  scheduled,

  // EN: The phone's settings do not let the app notify.
  // FR: Les réglages du téléphone ne laissent pas l'appli notifier.
  blocked,

  // EN: The phone did not accept it; tried again at the next refresh.
  // FR: Le téléphone ne l'a pas accepté ; nouvel essai au prochain rafraîchissement.
  failed,

  // EN: Beyond [AlertScheduler.maxPending]; it enters once earlier ones are delivered.
  // FR: Au-delà de [AlertScheduler.maxPending] ; il entre quand de plus proches sont
  //     livrés.
  waiting,

  // EN: The moment the user chose is behind us, though the target date is not. Decided
  //     by AlertRepository: such a reminder is never handed to the scheduler.
  // FR: L'instant choisi est passé, mais pas la date de la cible. Décidé par
  //     AlertRepository : un tel rappel n'est jamais remis au planificateur.
  passed,
}

// EN: The outcome of one scheduling pass. [blocked] stands apart from the per-alert
//     results because it concerns the whole app, including alerts with no date yet.
// FR: Le résultat d'une passe de planification. [blocked] est séparé des résultats par
//     alerte car il concerne toute l'appli, y compris les alertes encore sans date.
class ScheduleReport {
  final bool blocked;
  final Map<String, ReminderDelivery> byAlertId;

  const ScheduleReport({this.blocked = false, this.byAlertId = const {}});

  // EN: The same result for every entry, e.g. when the notification stack is down.
  // FR: Le même résultat pour chaque entrée, p. ex. si la pile est indisponible.
  ScheduleReport.all(
    List<ScheduledAlert> schedule,
    ReminderDelivery delivery, {
    this.blocked = false,
  }) : byAlertId = {for (final s in schedule) s.alert.id: delivery};
}

abstract class AlertScheduler {
  // EN: iOS keeps 64 pending notifications and drops the rest without a word; a small
  //     margin is left. The same number on Android, so that both behave alike.
  // FR: iOS garde 64 notifications en attente et abandonne les autres sans rien dire ;
  //     une petite marge est laissée. Même nombre sur Android, pour un comportement
  //     identique.
  static const maxPending = 60;

  // EN: Ask the OS for notification permission if not yet granted. Returns
  //     true when notifications are allowed. Called by the UI when the user
  //     creates their FIRST alert — never preemptively at app launch, because
  //     asking for a permission before the user has expressed any interest is
  //     both bad UX and contrary to the app's data-minimalism posture.
  // FR: Demander à l'OS la permission de notifier si pas encore accordée.
  //     Retourne true quand les notifications sont permises. Appelé par
  //     l'interface quand l'utilisateur crée sa PREMIÈRE alerte — jamais
  //     préventivement au lancement, car demander une permission avant que
  //     l'utilisateur ait exprimé un intérêt est à la fois une mauvaise
  //     expérience et contraire à la posture de minimalisme de l'appli.
  Future<bool> ensurePermissions();

  // EN: Make the pending schedule equal to [schedule], always the full set, and report
  //     what the phone did with each entry. A reminder that is still right must survive
  //     a failed update; one that is no longer right must not.
  // FR: Rendre l'horaire en attente égal à [schedule], toujours l'ensemble complet, et
  //     rapporter ce que le téléphone a fait de chaque entrée. Un rappel encore juste
  //     doit survivre à une mise à jour échouée ; un rappel périmé, non.
  Future<ScheduleReport> reschedule(List<ScheduledAlert> schedule);
}
