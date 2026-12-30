import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  // EN: Written by lib/services/storage_service.dart (_kAppLockKey); the "flutter." prefix
  //     is added by shared_preferences. identity_test.dart checks that the names agree.
  // FR: Écrit par lib/services/storage_service.dart (_kAppLockKey) ; le préfixe
  //     « flutter. » est ajouté par shared_preferences. identity_test.dart vérifie que les
  //     noms concordent.
  private static let appLockKey = "flutter.snowbird.settings.appLock.v1"

  private var cover: UIView?

  // EN: Here rather than at launch: Apple's sheet needs a visible screen to appear on.
  // FR: Ici plutôt qu'au lancement : la feuille d'Apple exige un écran visible.
  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    cover?.removeFromSuperview()
    cover = nil
    AgeSignal.requestIfRequired(from: window?.rootViewController)
  }

  // EN: With the app lock on (WRK-11), a plain cover hides the record from the app
  //     switcher and from the picture iOS keeps of the app. Done here, not in Dart:
  //     iOS may take that picture before Flutter draws again. This moment also comes
  //     with the Face ID prompt or the notification list; the cover is then simply
  //     behind them. The lock itself stays with AppLockGate.
  // FR: Avec le verrouillage activé (WRK-11), un simple écran couvre la fiche dans le
  //     sélecteur d'applis et dans l'image qu'iOS garde de l'appli. Fait ici, pas en
  //     Dart : iOS peut prendre cette image avant que Flutter ne redessine. Ce moment
  //     survient aussi avec l'invite Face ID ou la liste des notifications ; l'écran est
  //     alors simplement derrière. Le verrou lui-même reste à AppLockGate.
  override func sceneWillResignActive(_ scene: UIScene) {
    super.sceneWillResignActive(scene)
    guard cover == nil, let window = window,
      UserDefaults.standard.bool(forKey: SceneDelegate.appLockKey)
    else { return }
    let view = UIView(frame: window.bounds)
    view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.backgroundColor = .systemBackground
    let lock = UIImageView(image: UIImage(systemName: "lock"))
    lock.tintColor = .secondaryLabel
    lock.contentMode = .scaleAspectFit
    lock.frame = CGRect(x: 0, y: 0, width: 48, height: 48)
    lock.center = view.center
    lock.autoresizingMask = [
      .flexibleTopMargin, .flexibleBottomMargin, .flexibleLeftMargin, .flexibleRightMargin,
    ]
    view.addSubview(lock)
    window.addSubview(view)
    cover = view
  }
}
