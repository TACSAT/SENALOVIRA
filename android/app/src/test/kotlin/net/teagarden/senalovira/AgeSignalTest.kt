package net.teagarden.senalovira

import android.app.Activity
import com.google.android.gms.tasks.Task
import com.google.android.play.agesignals.AgeSignalsAccessRequest
import com.google.android.play.agesignals.AgeSignalsAccessResult
import com.google.android.play.agesignals.AgeSignalsException
import com.google.android.play.agesignals.AgeSignalsManager
import com.google.android.play.agesignals.AgeSignalsRequest
import com.google.android.play.agesignals.AgeSignalsResult
import com.google.android.play.agesignals.ApplicableAgeFeaturesResult
import com.google.android.play.agesignals.model.AgeSignalsErrorCode
import com.google.android.play.agesignals.model.AgeSignalsStatus
import com.google.android.play.agesignals.model.ApplicableAgeFeature
import com.google.android.play.agesignals.testing.FakeAgeSignalsManager
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

// EN: PRIVACY.md says the app asks only where the law requires it, once per device, and
//     keeps only the fact that it asked. These tests hold it to that with Google's own
//     stand-in client; the real one works only for an app installed from Google Play.
// FR: PRIVACY.md dit que l'appli demande seulement là où la loi l'exige, une fois par
//     appareil, et ne garde que le fait d'avoir demandé. Ces tests le vérifient avec le
//     client factice de Google ; le vrai ne marche que pour une appli installée depuis
//     Google Play.
class AgeSignalTest {
    @get:Rule val folder = TemporaryFolder()

    private val fake = FakeAgeSignalsManager()
    private var accessRequests = 0
    private var ageReads = 0
    private val marker get() = File(folder.root, "age-signal-asked")

    private val manager = object : AgeSignalsManager by fake {
        override fun requestAgeSignalsAccess(
            request: AgeSignalsAccessRequest,
        ): Task<AgeSignalsAccessResult> {
            accessRequests++
            return fake.requestAgeSignalsAccess(request)
        }

        override fun checkAgeSignals(request: AgeSignalsRequest): Task<AgeSignalsResult> {
            ageReads++
            return fake.checkAgeSignals(request)
        }
    }

    private fun play(mandatory: Boolean, status: Int = AgeSignalsStatus.SHARED) {
        fake.setNextApplicableAgeFeaturesResult(
            ApplicableAgeFeaturesResult.builder()
                .setFeatures(
                    if (mandatory) setOf(ApplicableAgeFeature.MANDATORY_SHARING) else setOf(),
                )
                .build(),
        )
        fake.setNextAgeSignalsAccessResult(
            AgeSignalsAccessResult.builder().setAgeSignalsStatus(status).build(),
        )
        fake.setNextAgeSignalsResult(
            AgeSignalsResult.builder().setAgeLower(13).setAgeUpper(15).build(),
        )
    }

    private fun ask() = AgeSignal.request(manager, Activity(), marker) { it.run() }

    @Test fun `asks nothing where the law does not require it`() {
        play(mandatory = false)
        ask()
        assertEquals(0, accessRequests)
        assertEquals(0, ageReads)
        assertFalse(marker.exists())
    }

    @Test fun `asks once where required and keeps only an empty file`() {
        play(mandatory = true)
        ask()
        ask()
        assertEquals(1, accessRequests)
        assertEquals(1, ageReads)
        assertTrue(marker.exists())
        assertEquals(0L, marker.length())
        assertEquals(listOf(marker.name), folder.root.list()!!.toList())
    }

    @Test fun `an unverified or unshared age is not read and is tried again later`() {
        for (status in listOf(
            AgeSignalsStatus.VERIFICATION_REQUIRED,
            AgeSignalsStatus.NOT_SHARED,
        )) {
            play(mandatory = true, status = status)
            ask()
        }
        assertEquals(2, accessRequests)
        assertEquals(0, ageReads)
        assertFalse(marker.exists())
    }

    @Test fun `a failure is silent and tried again later`() {
        play(mandatory = true)
        fake.setNextAgeSignalsException(AgeSignalsException(AgeSignalsErrorCode.NETWORK_ERROR))
        assertFalse(ask().isSuccessful)
        assertFalse(marker.exists())
    }

    @Test fun `a phone without Google Play asks nothing`() {
        fake.setNextApplicableAgeFeaturesException(
            AgeSignalsException(AgeSignalsErrorCode.PLAY_STORE_NOT_FOUND),
        )
        assertFalse(ask().isSuccessful)
        assertEquals(0, accessRequests)
    }
}
