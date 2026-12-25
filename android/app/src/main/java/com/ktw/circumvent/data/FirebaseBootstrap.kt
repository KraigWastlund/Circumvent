package com.ktw.circumvent.data

import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.FirebaseFirestoreSettings
import com.google.firebase.firestore.PersistentCacheSettings
import com.google.firebase.storage.FirebaseStorage

object FirebaseBootstrap {
    fun configure() {
        val firestore = FirebaseFirestore.getInstance()
        firestore.firestoreSettings = FirebaseFirestoreSettings.Builder()
            .setLocalCacheSettings(PersistentCacheSettings.newBuilder().build())
            .build()
        // The default is ten minutes, a long wait for "Upload timed out".
        FirebaseStorage.getInstance().maxUploadRetryTimeMillis = 60_000
    }
}
