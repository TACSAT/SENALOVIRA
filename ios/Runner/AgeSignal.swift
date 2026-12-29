// EN: The age signal that some places require (Texas since June 2026, California from
//     January 2027, others to follow). There, an app must ask Apple for the user's age
//     range even if, like this one, it has nothing restricted by age.
//
//     - Asked only when Apple says the law requires it for this person: California
//       also forbids asking without a legal reason.
//     - The answer is dropped here. Every feature is the same at every age, so the app
//       has no use for it: it is not stored, logged or passed to the Dart code.
//     - Asked once per device. The only thing kept is an empty file saying so, left out
//       of the phone backup because a new phone must be asked again. It holds nothing
//       about the user, so the rule that records follow the backup does not apply.
//     - A failure never blocks the app: it tries again at the next start.
//
//     If a feature is ever restricted by age, this must change first.
// FR: Le signal d'âge que certains endroits exigent (Texas depuis juin 2026, Californie
//     dès janvier 2027, d'autres à venir). Une appli doit y demander à Apple la tranche
//     d'âge de l'utilisateur même si, comme celle-ci, elle n'a rien de réservé à un âge.
//
//     - Demandé seulement quand Apple indique que la loi l'exige pour cette personne :
//       la Californie interdit aussi de demander sans motif légal.
//     - La réponse est abandonnée ici. Chaque fonction est la même à tout âge, donc
//       l'appli n'en a aucun usage : elle n'est ni conservée, ni journalisée, ni
//       transmise au code Dart.
//     - Demandé une fois par appareil. Seul un fichier vide en garde la trace, exclu de
//       la sauvegarde car un nouveau téléphone doit être interrogé de nouveau. Il ne
//       contient rien sur l'utilisateur ; la règle voulant que les données suivent la
//       sauvegarde ne s'applique donc pas.
//     - Un échec ne bloque jamais l'appli : nouvel essai au prochain démarrage.
//
//     Si une fonction est un jour réservée à un âge, ceci doit d'abord changer.

import DeclaredAgeRange
import UIKit

@MainActor
enum AgeSignal {
  // EN: One try per start: closing Apple's sheet makes the app active again, which
  //     would otherwise ask in a loop.
  // FR: Un essai par démarrage : fermer la feuille d'Apple réactive l'appli, ce qui
  //     relancerait sinon la demande en boucle.
  private static var tried = false

  static func requestIfRequired(from controller: UIViewController?) {
    guard #available(iOS 26.2, *), !tried, let controller, !alreadyAsked else { return }
    tried = true
    Task {
      do {
        guard try await isRequired() else { return }
        // EN: The age groups named by the state laws: under 13, 13-15, 16-17, 18+.
        // FR: Les groupes d'âge des lois d'État : moins de 13, 13-15, 16-17, 18+.
        _ = try await AgeRangeService.shared.requestAgeRange(
          ageGates: 13, 16, 18, in: controller)
        try rememberAsked()
      } catch {
        // EN: Not remembered, so the next start tries again.
        // FR: Rien n'est retenu : le prochain démarrage réessaie.
      }
    }
  }

  // EN: iOS 26.4 names the exact duty; 26.2 and 26.3 only say whether the person is in a
  //     place with such rules. Earlier versions offer neither, so nothing is asked.
  // FR: iOS 26.4 nomme l'obligation exacte ; 26.2 et 26.3 disent seulement si la personne
  //     est dans un lieu visé. Les versions antérieures n'offrent ni l'un ni l'autre :
  //     rien n'est demandé.
  @available(iOS 26.2, *)
  private static func isRequired() async throws -> Bool {
    if #available(iOS 26.4, *) {
      return try await AgeRangeService.shared.requiredRegulatoryFeatures
        .contains(.declaredAgeRangeRequired)
    }
    return try await AgeRangeService.shared.isEligibleForAgeFeatures
  }

  @available(iOS 26.2, *)
  private static var marker: URL {
    URL.applicationSupportDirectory.appending(path: "age-signal-asked")
  }

  @available(iOS 26.2, *)
  private static var alreadyAsked: Bool {
    FileManager.default.fileExists(atPath: marker.path)
  }

  @available(iOS 26.2, *)
  private static func rememberAsked() throws {
    var file = marker
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: file)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try file.setResourceValues(values)
  }
}
