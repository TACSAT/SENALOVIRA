// EN: Name, maker and links. The name is final; it is written once in Dart and
//     repeated only in the two native labels; this keeps them in step and makes sure no
//     earlier name or maker is still shown to anyone.
// FR: Nom, auteur et liens. Le nom est définitif ; il est écrit une fois en Dart et
//     répété seulement dans les deux libellés natifs ; ceci les garde d'accord et vérifie
//     qu'aucun ancien nom ou auteur n'est encore montré.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snowbird_in_usa_tracker/config/app_identity.dart';
import 'package:snowbird_in_usa_tracker/config/app_links.dart';
import 'package:snowbird_in_usa_tracker/services/record_files.dart';

void main() {
  test('the native labels match the name', () {
    expect(AppIdentity.name, 'SENALOVIRA');
    expect(AppIdentity.maker, 'teagarden.net');
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:label="${AppIdentity.name}"'));
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    for (final key in ['CFBundleDisplayName', 'CFBundleName']) {
      expect(
        plist,
        matches(
          RegExp('<key>$key</key>\\s*<string>${AppIdentity.name}</string>'),
        ),
      );
    }
  });

  // EN: An export declaration made by the owner (store/privacy-forms.md). If the
  //     app's own code ever uses encryption, the answer must be reviewed first.
  // FR: Une déclaration d'exportation faite par le propriétaire
  //     (store/privacy-forms.md). Si le code de l'appli utilise un jour du
  //     chiffrement, il faut d'abord revoir la réponse.
  test('the encryption declaration matches the code', () {
    expect(
      File('ios/Runner/Info.plist').readAsStringSync(),
      matches(
        RegExp(r'<key>ITSAppUsesNonExemptEncryption</key>\s*<false/>'),
      ),
    );
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      expect(
        file.readAsStringSync(),
        isNot(
          matches(
            RegExp('package:(crypto|encrypt|cryptography|pointycastle)/'
                '|HttpClient|SecurityContext|SecureSocket'),
          ),
        ),
        reason: file.path,
      );
    }
  });

  // EN: PRIVACY.md promises that the age range is neither kept, used nor sent. The
  //     only native code that sees it must therefore not store, log or pass it on, and
  //     must ask only where the law requires it.
  // FR: PRIVACY.md promet que la tranche d'âge n'est ni conservée, ni utilisée, ni
  //     transmise. Le seul code natif qui la voit ne doit donc pas la stocker, la
  //     journaliser ni la passer plus loin, et ne la demander que si la loi l'exige.
  test('the age answer is dropped and asked for only where required', () {
    final code = File('ios/Runner/AgeSignal.swift')
        .readAsLinesSync()
        .where((line) => !line.trimLeft().startsWith('//'))
        .join('\n');
    expect(code, contains('guard try await isRequired() else { return }'));
    expect(
      code,
      contains('_ = try await AgeRangeService.shared.requestAgeRange('),
    );
    expect('requestAgeRange('.allMatches(code), hasLength(1));
    expect(
      code,
      isNot(
        matches(
          RegExp('UserDefaults|FlutterMethodChannel|URLSession|NSLog'
              r'|print\(|Logger|lowerBound|upperBound'),
        ),
      ),
    );
    final project =
        File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect(
      'CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;'
          .allMatches(project),
      hasLength(3),
      reason: 'debug, release and profile',
    );
    for (final word in ['Age range:', "Tranche d'âge :", 'Rango de edad:']) {
      expect(File('PRIVACY.md').readAsStringSync(), contains('**$word**'));
    }
  });

  // EN: The same promise on Android. AgeSignalTest.kt checks the behaviour; this checks
  //     that the code never touches the answer or sends it anywhere.
  // FR: La même promesse sur Android. AgeSignalTest.kt vérifie le comportement ; ceci
  //     vérifie que le code ne touche jamais à la réponse et ne l'envoie nulle part.
  test('the Android age answer is dropped too', () {
    final code = File(
      'android/app/src/main/kotlin/net/teagarden/senalovira/AgeSignal.kt',
    )
        .readAsLinesSync()
        .where((line) => !line.trimLeft().startsWith('//'))
        .join('\n');
    expect(code, contains('ApplicableAgeFeature.MANDATORY_SHARING in'));
    expect(code, contains('noBackupFilesDir'));
    expect('checkAgeSignals('.allMatches(code), hasLength(1));
    expect(
      code,
      isNot(
        matches(
          RegExp('SharedPreferences|MethodChannel|Log\\.|println|write'
              '|ageLower|ageUpper|ageRangeSource|installId'),
        ),
      ),
    );
  });

  // EN: Native code hides the app-switcher picture (R3) and reads the lock setting under
  //     its stored name. A different name would fail silently, with the lock still on.
  // FR: Le code natif cache l'image du sélecteur d'applis (R3) et lit le réglage du
  //     verrouillage sous son nom enregistré. Un nom différent échouerait en silence,
  //     alors que le verrouillage resterait activé.
  test('native code reads the app lock under the name Dart writes', () {
    final dart = File('lib/services/storage_service.dart').readAsStringSync();
    final key = RegExp(r"_kAppLockKey = '([^']+)'").firstMatch(dart)![1];
    for (final path in [
      'ios/Runner/SceneDelegate.swift',
      'android/app/src/main/kotlin/net/teagarden/senalovira/MainActivity.kt',
    ]) {
      expect(
        File(path).readAsStringSync(),
        contains('"flutter.$key"'),
        reason: path,
      );
    }
  });

  // EN: The stores know the app by this ID alone. After the first upload it can never
  //     change: another ID is another app, without the user's records. It is therefore
  //     written out here, not taken from the name.
  // FR: Les magasins ne connaissent l'appli que par cet identifiant. Après le premier
  //     envoi, il ne peut plus changer : un autre identifiant est une autre appli, sans
  //     les données de l'utilisateur. Il est donc écrit ici en entier, sans dépendre du
  //     nom.
  // EN: The records file must be in the phone's backup and only the spare left out; a
  //     different name on one side would silently change that.
  // FR: Le fichier des enregistrements doit être dans la sauvegarde du téléphone, et le
  //     double seul exclu ; un nom différent d'un côté changerait cela en silence.
  test('only the folder of the spare is left out of phone backups', () {
    const folder = RecordFiles.localFolder;
    for (final name in ['backup_rules', 'data_extraction_rules']) {
      final rules = File('android/app/src/main/res/xml/$name.xml')
          .readAsStringSync()
          .replaceAll(RegExp('<!--.*?-->', dotAll: true), '');
      final excluded = RegExp('<exclude [^>]*>').allMatches(rules);
      expect(excluded, isNotEmpty);
      for (final rule in excluded) {
        expect(
          rule.group(0),
          '<exclude domain="root" path="databases/$folder/" />',
        );
      }
      expect(rules, isNot(contains('<include')));
    }
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:allowBackup="true"'));
    expect(manifest, contains('"@xml/backup_rules"'));
    expect(manifest, contains('"@xml/data_extraction_rules"'));

    final swift = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    expect(swift, contains('appendingPathComponent("$folder"'));
    expect('isExcludedFromBackup'.allMatches(swift), hasLength(1));
    expect(RecordFiles.fileName, isNot(contains(folder)));
  });

  test('the app ID is the permanent one on both platforms', () {
    const id = 'net.teagarden.senalovira';
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('applicationId = "$id"'));
    expect(gradle, contains('namespace = "$id"'));
    final project =
        File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect(
      RegExp('PRODUCT_BUNDLE_IDENTIFIER = (.*);')
          .allMatches(project)
          .map((m) => m[1])
          .toSet(),
      {id, '$id.RunnerTests'},
    );
  });

  test('no shown text hard-codes a name or an earlier maker', () {
    for (final locale in ['en', 'fr', 'es']) {
      final arb = jsonDecode(
        File('lib/l10n/app_$locale.arb').readAsStringSync(),
      ) as Map<String, dynamic>;
      for (final MapEntry(:key, :value) in arb.entries) {
        if (key.startsWith('@')) continue;
        for (final banned in [
          'snowbird',
          'senalovira',
          'veidima',
          'veiðima',
        ]) {
          expect(
            (value as String).toLowerCase(),
            isNot(contains(banned)),
            reason: '$locale $key',
          );
        }
      }
    }
  });

  test('public documents name the maker and not the earlier one', () {
    for (final path in [
      'README.md',
      'PRIVACY.md',
      'RELEASING.md',
      'LICENSE',
      '.github/ISSUE_TEMPLATE/config.yml',
    ]) {
      final text = File(path).readAsStringSync();
      expect(text, contains(AppIdentity.maker), reason: path);
      expect(
        text.toLowerCase(),
        isNot(matches(RegExp('vei[dð]ima[dð]ur'))),
        reason: path,
      );
    }
  });

  test('every page is on the maker site, in the app language', () {
    for (final page in AppPage.values) {
      for (final lang in ['en', 'fr', 'es']) {
        final uri = AppLinks.page(page, lang);
        expect(uri.scheme, 'https');
        expect(uri.host, AppIdentity.maker);
        expect(uri.path, startsWith('/apps/days/'));
        expect(uri.queryParameters, {'lang': lang});
        // EN: The path must survive a change of name.
        // FR: Le chemin doit survivre à un changement de nom.
        expect(
          uri.path.toLowerCase(),
          isNot(contains(AppIdentity.name.toLowerCase())),
        );
      }
    }
    expect(
      {for (final p in AppPage.values) AppLinks.page(p, 'en').path},
      hasLength(AppPage.values.length),
    );
  });

  test('the app never asks for a contribution', () {
    // EN: Owner decision, 2026-12-24: outside the United States, Apple does not
    //     clearly allow a link to another way to pay. Read both stores' rules
    //     again before removing this test (PLAN.md, Donations).
    // FR: Décision du propriétaire, 2026-12-24 : hors des États-Unis, Apple
    //     n'autorise pas clairement un lien vers un autre moyen de paiement.
    //     Relire les règles des deux magasins avant de retirer ce test
    //     (PLAN.md, Donations).
    for (final lang in ['en', 'fr', 'es']) {
      final words = File('lib/l10n/app_$lang.arb').readAsStringSync();
      expect(
        words.toLowerCase(),
        isNot(matches(RegExp('contribu|donat|donaci|faire un don'))),
        reason: lang,
      );
    }
    for (final page in AppPage.values) {
      expect(page.name, isNot(contains('contribut')));
    }
  });

  test('the link checker covers exactly the pages the app opens', () {
    final script = File('tools/check_links.sh').readAsStringSync();
    for (final page in AppPage.values) {
      expect(script, contains(AppLinks.page(page, 'en').path));
    }
    expect('/apps/days/'.allMatches(script).length, AppPage.values.length);
  });
}
