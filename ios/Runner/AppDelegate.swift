import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // EN: Without this, iOS does not show an alert that fires while the app is open.
    // FR: Sans ceci, iOS n'affiche pas une alerte déclenchée pendant que l'appli est
    //     ouverte.
    UNUserNotificationCenter.current().delegate = self
    leaveSpareOutOfBackup()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // EN: The records file is in the phone's backup. The folder beside it, with the spare
  //     copy and damaged files, is not: it would only repeat the same records. A failure
  //     changes nothing but the size of the backup. The folder name comes from
  //     lib/services/record_files.dart.
  // FR: Le fichier des enregistrements est dans la sauvegarde du téléphone. Le dossier à
  //     côté, avec le double et les fichiers abîmés, n'y est pas : il ne ferait que
  //     répéter les mêmes données. Un échec ne change que la taille de la sauvegarde. Le
  //     nom du dossier vient de lib/services/record_files.dart.
  private func leaveSpareOutOfBackup() {
    let files = FileManager.default
    guard
      let support = try? files.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    else { return }
    var folder = support.appendingPathComponent("not-in-backup", isDirectory: true)
    try? files.createDirectory(at: folder, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
