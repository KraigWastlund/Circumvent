package com.ktw.circumvent

import android.app.Application
import android.content.Context
import com.ktw.circumvent.data.AppDiagnostics
import com.ktw.circumvent.data.AppearanceSetting

class CircumventApplication : Application() {
    lateinit var diagnostics: AppDiagnostics
        private set

    /** Also runs when a push starts the app without a screen. Firebase has already started by now. */
    override fun onCreate() {
        super.onCreate()
        diagnostics = AppDiagnostics.create(this)
        diagnostics.start()
        AppearanceSetting(this).applyToApp()
    }
}

val Context.diagnostics: AppDiagnostics
    get() = (applicationContext as CircumventApplication).diagnostics
