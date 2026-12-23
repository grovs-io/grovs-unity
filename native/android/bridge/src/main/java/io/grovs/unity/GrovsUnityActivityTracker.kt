package io.grovs.unity

import android.app.Activity
import android.app.Application
import android.content.Intent
import android.os.Bundle
import java.lang.ref.WeakReference
import java.util.WeakHashMap

/**
 * Remembers the visible activity and reports every activity start, plus every resume that
 * brings an intent the last report didn't see.
 *
 * Unity's activity is singleTask: a link that opens the app while it's running arrives in
 * onNewIntent, which Unity handles with setIntent. On Android 9 and later that happens after
 * onStart and before onResume, so the start report still carries the previous intent. Without
 * the resume report, Grovs would stay one link behind.
 */
class GrovsUnityActivityTracker(
    private val onStarted: (Activity) -> Unit
) : Application.ActivityLifecycleCallbacks {
    @Volatile
    private var currentRef: WeakReference<Activity>? = null

    // The intent each activity had when it was last reported. Only touched on the main thread.
    private val reportedIntents = WeakHashMap<Activity, Intent?>()

    val current: Activity?
        get() = currentRef?.get()

    override fun onActivityStarted(activity: Activity) {
        currentRef = WeakReference(activity)
        report(activity)
    }

    override fun onActivityResumed(activity: Activity) {
        currentRef = WeakReference(activity)
        // Identity, not equality: the same link opened twice is two intents, and both count.
        if (!reportedIntents.containsKey(activity) || reportedIntents[activity] !== activity.intent)
            report(activity)
    }

    override fun onActivityDestroyed(activity: Activity) {
        if (current === activity) currentRef = null
        reportedIntents.remove(activity)
    }

    private fun report(activity: Activity) {
        reportedIntents[activity] = activity.intent
        onStarted(activity)
    }

    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}
    override fun onActivityPaused(activity: Activity) {}
    override fun onActivityStopped(activity: Activity) {}
    override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
}
