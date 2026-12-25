package com.ktw.circumvent.data

import com.google.firebase.appcheck.AppCheckProviderFactory
import com.google.firebase.appcheck.debug.DebugAppCheckProviderFactory

/** For builds installed directly. Writes this phone's debug token to logcat, to be added in the Firebase console. */
val debugAppCheckFactory: (() -> AppCheckProviderFactory)? = { DebugAppCheckProviderFactory.getInstance() }
