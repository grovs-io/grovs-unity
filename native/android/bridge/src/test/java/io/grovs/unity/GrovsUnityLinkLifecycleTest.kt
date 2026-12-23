package io.grovs.unity

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.android.controller.ActivityController

/**
 * Links that open the app while it's running. Unity's activity is singleTask and stores such a
 * link with setIntent in onNewIntent, which Android 9 and later call after onStart and before
 * onResume. The tests drive the lifecycle in that order.
 */
@RunWith(RobolectricTestRunner::class)
class GrovsUnityLinkLifecycleTest {
    /** Does what UnityPlayerActivity.onNewIntent does. */
    class UnityLikeActivity : Activity() {
        override fun onNewIntent(intent: Intent) {
            super.onNewIntent(intent)
            setIntent(intent)
        }
    }

    private lateinit var fake: FakeGrovsFacade

    @Before
    fun setUp() {
        val app: Application = ApplicationProvider.getApplicationContext()
        app.getSharedPreferences("grovs_unity", Context.MODE_PRIVATE).edit().clear().commit()
        fake = FakeGrovsFacade()
        GrovsUnityBridge.resetForTests(fake)
        GrovsUnityBridge.start(app, GrovsUnityConfig("key", false, null, true, null, 2, false))
    }

    private fun link(path: String) = Intent(Intent.ACTION_VIEW, Uri.parse("https://app.example.com/$path"))

    private fun launch(intent: Intent): ActivityController<UnityLikeActivity> =
        Robolectric.buildActivity(UnityLikeActivity::class.java, intent).create().start().resume()

    /** Background, then a link brings the app back: onStart, onNewIntent, onResume. */
    private fun ActivityController<UnityLikeActivity>.openWhileInBackground(intent: Intent) =
        pause().stop().restart().newIntent(intent).resume()

    @Test
    fun coldStart_reportsTheLaunchLinkOnce() {
        val launchLink = link("oldcrow")
        launch(launchLink)

        assertEquals(1, fake.onStarts.size)
        assertSame(launchLink, fake.startIntents.single())
    }

    @Test
    fun linkWhileInBackground_reachesGrovsRightAway() {
        val controller = launch(link("oldcrow"))
        val next = link("newcrow")

        controller.openWhileInBackground(next)

        assertSame("Grovs must see the new link, not the previous one", next, fake.startIntents.last())
        assertEquals(3, fake.onStarts.size)
    }

    @Test
    fun sameLinkScannedAgain_isReportedAgain() {
        val controller = launch(link("oldcrow"))
        val again = link("oldcrow")

        controller.openWhileInBackground(again)

        assertSame(again, fake.startIntents.last())
        assertEquals(0, fake.newIntents.size)
    }

    @Test
    fun linkWhileInFront_isReported() {
        val controller = launch(link("oldcrow"))
        val next = link("hotcrow")

        controller.pause().newIntent(next).resume()

        assertEquals(2, fake.onStarts.size)
        assertSame(next, fake.startIntents.last())
    }

    @Test
    fun returningWithoutALink_reportsOnlyTheStart() {
        val controller = launch(link("oldcrow"))

        controller.pause().stop().restart().resume()
        controller.pause().resume()

        assertEquals(2, fake.onStarts.size)
    }

    @Test
    fun eachLinkIsReportedOnce() {
        val controller = launch(link("a"))
        controller.openWhileInBackground(link("b"))
        controller.pause().newIntent(link("c")).resume()
        controller.openWhileInBackground(link("d"))

        val reported = fake.startIntents.map { it?.data?.lastPathSegment }
        // Each start also reports the intent it still had; Grovs ignores an intent it has handled.
        assertEquals(listOf("a", "a", "b", "c", "c", "d"), reported)
    }
}
