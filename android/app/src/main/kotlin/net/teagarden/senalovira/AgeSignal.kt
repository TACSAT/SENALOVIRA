package net.teagarden.senalovira

import android.app.Activity
import androidx.core.content.ContextCompat
import com.google.android.gms.tasks.Task
import com.google.android.gms.tasks.Tasks
import com.google.android.play.agesignals.AgeSignalsAccessRequest
import com.google.android.play.agesignals.AgeSignalsManager
import com.google.android.play.agesignals.AgeSignalsManagerFactory
import com.google.android.play.agesignals.AgeSignalsRequest
import com.google.android.play.agesignals.ApplicableAgeFeaturesRequest
import com.google.android.play.agesignals.model.AgeSignalsStatus
import com.google.android.play.agesignals.model.ApplicableAgeFeature
import java.io.File
import java.util.concurrent.Executor

// EN: The age signal that some places require (Texas, California from January 2027,
//     others to follow), as in ios/Runner/AgeSignal.swift. There, an app must ask the
//     store for the user's age range even if, like this one, it has nothing restricted
//     by age.
//
//     - Asked only when Google Play says sharing is mandatory for this person. Elsewhere
//       Google would show its own question, which this app has no reason to cause.
//     - The answer is dropped here. Every feature is the same at every age, so it is not
//       read, stored, logged or passed to the Dart code.
//     - Asked once per device. The only thing kept is an empty file saying so, in the
//       folder Android leaves out of backups, because a new phone must be asked again.
//     - A failure never blocks the app: no Google Play, no network, or an age not yet
//       verified in the Play Store. It tries again at the next start.
//     - The app itself still has no internet permission: Google Play does the work.
//
//     If a feature is ever restricted by age, this must change first.
// FR: Le signal d'âge que certains endroits exigent (Texas, Californie dès janvier 2027,
//     d'autres à venir), comme dans ios/Runner/AgeSignal.swift. Une appli doit y demander
//     au magasin la tranche d'âge de l'utilisateur même si, comme celle-ci, elle n'a rien
//     de réservé à un âge.
//
//     - Demandé seulement quand Google Play indique que le partage est obligatoire pour
//       cette personne. Ailleurs, Google poserait sa propre question, que cette appli n'a
//       aucune raison de provoquer.
//     - La réponse est abandonnée ici. Chaque fonction est la même à tout âge : elle n'est
//       ni lue, ni conservée, ni journalisée, ni transmise au code Dart.
//     - Demandé une fois par appareil. Seul un fichier vide en garde la trace, dans le
//       dossier qu'Android exclut des sauvegardes, car un nouveau téléphone doit être
//       interrogé de nouveau.
//     - Un échec ne bloque jamais l'appli : pas de Google Play, pas de réseau, ou un âge
//       pas encore vérifié dans le Play Store. Nouvel essai au prochain démarrage.
//     - L'appli elle-même n'a toujours pas la permission Internet : Google Play s'en
//       charge.
//
//     Si une fonction est un jour réservée à un âge, ceci doit d'abord changer.
internal object AgeSignal {
    // EN: One try per start. Android recreates the activity at will, and returning to the
    //     app resumes it; neither is a reason to ask again.
    // FR: Un essai par démarrage. Android recrée l'activité à son gré, et revenir à
    //     l'appli la réactive ; ni l'un ni l'autre ne justifie une nouvelle demande.
    private var tried = false

    fun requestIfRequired(activity: Activity) {
        if (tried) return
        tried = true
        // EN: Also covers a phone where creating Google's client itself fails.
        // FR: Couvre aussi un téléphone où la création du client de Google échoue.
        runCatching {
            request(
                AgeSignalsManagerFactory.create(activity.applicationContext),
                activity,
                File(activity.noBackupFilesDir, "age-signal-asked"),
                ContextCompat.getMainExecutor(activity),
            )
        }
    }

    // EN: Apart from the entry point so that tests can pass Google's stand-in client.
    // FR: Séparé du point d'entrée pour que les tests passent le client factice de Google.
    fun request(
        manager: AgeSignalsManager,
        activity: Activity,
        marker: File,
        executor: Executor,
    ): Task<*> {
        if (marker.exists()) return Tasks.forCanceled<Unit>()
        return manager
            .getApplicableAgeFeatures(ApplicableAgeFeaturesRequest.builder().build())
            .onSuccessTask(executor) { applicable ->
                if (ApplicableAgeFeature.MANDATORY_SHARING in applicable.features()) {
                    manager.requestAgeSignalsAccess(
                        AgeSignalsAccessRequest.builder().setActivity(activity).build(),
                    )
                } else {
                    Tasks.forCanceled()
                }
            }
            .onSuccessTask(executor) { access ->
                if (access.ageSignalsStatus() == AgeSignalsStatus.SHARED) {
                    manager.checkAgeSignals(AgeSignalsRequest.builder().build())
                } else {
                    Tasks.forCanceled()
                }
            }
            // EN: The age range arrives here and goes no further.
            // FR: La tranche d'âge arrive ici et ne va pas plus loin.
            .onSuccessTask(executor) { _ -> Tasks.forResult(marker.createNewFile()) }
    }
}
