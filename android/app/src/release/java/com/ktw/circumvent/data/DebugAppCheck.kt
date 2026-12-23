package com.ktw.circumvent.data

import com.google.firebase.appcheck.AppCheckProviderFactory

/** Release builds use Play Integrity. */
val debugAppCheckFactory: (() -> AppCheckProviderFactory)? = null
