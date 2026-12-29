import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  // EN: Here rather than at launch: Apple's sheet needs a visible screen to appear on.
  // FR: Ici plutôt qu'au lancement : la feuille d'Apple exige un écran visible.
  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    AgeSignal.requestIfRequired(from: window?.rootViewController)
  }
}
