package net.teagarden.senalovira

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity

// EN: A FragmentActivity, because the optional app lock (WRK-11) shows the
//     phone's own biometric prompt, which needs one (local_auth).
// FR: Une FragmentActivity, car le verrouillage facultatif de l'appli (WRK-11)
//     affiche l'invite biométrique du téléphone, qui en exige une (local_auth).
class MainActivity : FlutterFragmentActivity() {
    private val settings: SharedPreferences by lazy {
        getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    }

    // EN: Kept in a field: Android itself holds only a weak reference to a listener. A
    //     null key means that everything was cleared.
    // FR: Gardé dans un champ : Android ne tient qu'une référence faible à un écouteur.
    //     Une clé nulle signifie que tout a été effacé.
    private val onSetting =
        SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == null || key == APP_LOCK_KEY) runOnUiThread { hidePreview() }
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        settings.registerOnSharedPreferenceChangeListener(onSetting)
        hidePreview()
    }

    override fun onDestroy() {
        settings.unregisterOnSharedPreferenceChangeListener(onSetting)
        super.onDestroy()
    }

    // EN: With the app lock on (WRK-11), the list of recent apps shows no picture of the
    //     record. Set in advance, because Android takes that picture as the app leaves.
    //     Before Android 13 the only reliable way is FLAG_SECURE, which also refuses
    //     screenshots while the lock is on.
    // FR: Avec le verrouillage activé (WRK-11), la liste des applis récentes ne montre
    //     aucune image de la fiche. Réglé d'avance, car Android prend cette image quand
    //     l'appli s'en va. Avant Android 13, le seul moyen fiable est FLAG_SECURE, qui
    //     refuse aussi les captures d'écran tant que le verrouillage est activé.
    private fun hidePreview() {
        val locked = settings.getBoolean(APP_LOCK_KEY, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(!locked)
        } else if (locked) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    // EN: Once the screen is in front, because Google Play needs a visible activity.
    // FR: Une fois l'écran au premier plan, car Google Play exige une activité visible.
    override fun onResume() {
        super.onResume()
        AgeSignal.requestIfRequired(this)
    }

    private companion object {
        // EN: Written by lib/services/storage_service.dart (_kAppLockKey); the "flutter."
        //     prefix is added by shared_preferences. identity_test.dart checks that the
        //     names agree.
        // FR: Écrit par lib/services/storage_service.dart (_kAppLockKey) ; le préfixe
        //     « flutter. » est ajouté par shared_preferences. identity_test.dart vérifie
        //     que les noms concordent.
        const val APP_LOCK_KEY = "flutter.snowbird.settings.appLock.v1"
    }
}
