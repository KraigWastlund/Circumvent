package com.ktw.circumvent.data

import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.MetadataChanges
import com.ktw.circumvent.model.PhoneLookup
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.model.UserProfile
import com.ktw.circumvent.util.PhoneNumberNormalizer
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.tasks.await

class UserRepository(
    private val db: FirebaseFirestore = FirebaseFirestore.getInstance(),
) {
    suspend fun fetchProfile(uid: String): UserProfile? {
        val snapshot = db.collection("users").document(uid).get().await()
        val data = snapshot.estimatedData ?: return null
        return FirestoreMapper.userProfile(uid, data)
    }

    /**
     * Null only when the server says there is no profile: that opens profile setup. An error ends
     * the flow; see `keepListening`.
     */
    fun observeProfile(uid: String): Flow<Reading<UserProfile?>> = callbackFlow {
        val registration = db.collection("users").document(uid)
            // Metadata changes too: they tell when the server has confirmed a missing profile.
            .addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
                if (snapshot == null) {
                    close(error ?: IllegalStateException("Your profile is unavailable."))
                    return@addSnapshotListener
                }
                val data = snapshot.estimatedData
                val profile = data?.let { FirestoreMapper.userProfile(uid, it) }
                trySend(documentReading(profile, exists = data != null, fromCache = snapshot.metadata.isFromCache))
            }
        awaitClose { registration.remove() }
    }

    suspend fun fetchPublicProfile(uid: String): PublicProfile? {
        val snapshot = db.collection("publicProfiles").document(uid).get().await()
        val data = snapshot.estimatedData ?: return null
        return FirestoreMapper.publicProfile(uid, data)
    }

    suspend fun lookupPhone(e164: String): PhoneLookup? {
        val snapshot = db.collection("phoneNumbers").document(e164).get().await()
        val data = snapshot.estimatedData ?: return null
        return FirestoreMapper.phoneLookup(e164, data)
    }

    suspend fun saveProfile(
        uid: String,
        phoneNumber: String,
        displayName: String,
        avatarColor: String,
        existing: UserProfile?,
    ) {
        val trimmed = displayName.trim()
        require(trimmed.length in 1..40) { "Enter a name between 1 and 40 characters." }

        val batch = db.batch()
        val userRef = db.collection("users").document(uid)
        val publicRef = db.collection("publicProfiles").document(uid)
        val phoneRef = db.collection("phoneNumbers").document(phoneNumber)

        if (existing == null) {
            batch.set(
                userRef,
                mapOf(
                    "uid" to uid,
                    "phoneNumber" to phoneNumber,
                    "displayName" to trimmed,
                    "avatarColor" to avatarColor,
                    "fcmTokens" to emptyMap<String, String>(),
                    "createdAt" to FieldValue.serverTimestamp(),
                    "updatedAt" to FieldValue.serverTimestamp(),
                ),
            )
        } else {
            batch.update(
                userRef,
                mapOf(
                    "displayName" to trimmed,
                    "avatarColor" to avatarColor,
                    "updatedAt" to FieldValue.serverTimestamp(),
                ),
            )
        }

        batch.set(
            publicRef,
            mapOf(
                "uid" to uid,
                "displayName" to trimmed,
                "avatarColor" to avatarColor,
                "updatedAt" to FieldValue.serverTimestamp(),
            ),
        )
        batch.set(
            phoneRef,
            mapOf(
                "uid" to uid,
                "displayName" to trimmed,
            ),
        )
        batch.commit().await()
    }

    suspend fun saveFcmToken(uid: String, deviceId: String, token: String) {
        db.collection("users").document(uid).update(
            mapOf(
                "fcmTokens.$deviceId" to token,
                "updatedAt" to FieldValue.serverTimestamp(),
            ),
        ).await()
    }

    suspend fun removeFcmToken(uid: String, deviceId: String) {
        db.collection("users").document(uid).update(
            mapOf(
                "fcmTokens.$deviceId" to FieldValue.delete(),
                "updatedAt" to FieldValue.serverTimestamp(),
            ),
        ).await()
    }

    fun notRegisteredMessage(phone: String): String =
        "${PhoneNumberNormalizer.prettyE164(phone)} is not on Circumvent yet."
}
