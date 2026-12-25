package com.ktw.circumvent.data

import com.google.firebase.firestore.FieldPath
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.MetadataChanges
import com.google.firebase.firestore.Source
import com.google.firebase.functions.FirebaseFunctions
import com.google.firebase.storage.FirebaseStorage
import com.google.firebase.storage.StorageException
import com.google.firebase.storage.StorageMetadata
import com.ktw.circumvent.model.PhoneLookup
import com.ktw.circumvent.model.ProfileEdit
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.model.Tapback
import com.ktw.circumvent.model.UserProfile
import com.ktw.circumvent.util.PhoneNumberNormalizer
import com.ktw.circumvent.util.ProfilePhotoPaths
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.tasks.await
import java.io.IOException
import java.util.UUID
import java.util.concurrent.TimeUnit

class UserRepository(
    private val db: FirebaseFirestore = FirebaseFirestore.getInstance(),
    private val storage: FirebaseStorage = FirebaseStorage.getInstance(),
    private val functions: FirebaseFunctions = FirebaseFunctions.getInstance(),
) {
    suspend fun fetchProfile(uid: String): UserProfile? {
        val snapshot = db.collection("users").document(uid).get().await()
        val data = snapshot.estimatedData ?: return null
        return FirestoreMapper.userProfile(uid, data)
    }

    /**
     * Null only when the server says there is no profile: the account is new, or was deleted (see
     * [isAccountDeleted]). An error ends the flow; see `keepListening`.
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

    /** What others see of someone. Null only when the server says it doesn't exist: they deleted their account. */
    fun observePublicProfile(uid: String): Flow<Reading<PublicProfile?>> = callbackFlow {
        val registration = db.collection("publicProfiles").document(uid)
            // Metadata changes too, as in observeProfile.
            .addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
                if (snapshot == null) {
                    close(error ?: IllegalStateException("This profile is unavailable."))
                    return@addSnapshotListener
                }
                val data = snapshot.estimatedData
                val profile = data?.let { FirestoreMapper.publicProfile(uid, it) }
                trySend(documentReading(profile, exists = data != null, fromCache = snapshot.metadata.isFromCache))
            }
        awaitClose { registration.remove() }
    }

    /** Whether the server already deleted this account's profile. Fails when the server can't be asked. */
    suspend fun isAccountDeleted(uid: String): Boolean =
        db.collection("deletedAccounts").document(uid).get(Source.SERVER).await().exists()

    /**
     * Deletes the signed-in person's account on the server. Safe to call again after a failure, or
     * when it's unknown whether an earlier call worked.
     */
    suspend fun deleteMyAccount() {
        functions.getHttpsCallable("deleteMyAccount")
            .withTimeout(DELETE_TIMEOUT_SECONDS, TimeUnit.SECONDS)
            .call()
            .await()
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
        /** Null for Auto. */
        bubbleTextColor: String?,
        existing: UserProfile?,
        initialPhotoURL: String? = null,
        /** Null for none. */
        chatDisplayName: String? = null,
    ) {
        val trimmed = displayName.trim()
        require(ProfileEdit.isValidName(trimmed)) { ProfileEdit.INVALID_NAME }

        val batch = db.batch()
        val userRef = db.collection("users").document(uid)
        val publicRef = db.collection("publicProfiles").document(uid)
        val phoneRef = db.collection("phoneNumbers").document(phoneNumber)
        val now = FieldValue.serverTimestamp()

        if (existing == null) {
            batch.set(
                userRef,
                ProfileFields.newUser(uid, phoneNumber, trimmed, avatarColor, now, initialPhotoURL, bubbleTextColor),
            )
        } else {
            val textColor = bubbleTextColor ?: FieldValue.delete()
            val chatName = chatDisplayName ?: FieldValue.delete()
            batch.update(userRef, ProfileFields.userUpdate(trimmed, avatarColor, textColor, chatName, now))
        }

        batch.set(
            publicRef,
            ProfileFields.publicCard(
                uid, trimmed, avatarColor, existing, now, initialPhotoURL, bubbleTextColor, chatDisplayName,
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

    /**
     * Uploads a finished JPEG and returns its download URL. Every photo gets a new name, so the URL
     * changes and other phones don't keep showing the old one.
     */
    suspend fun uploadProfilePhoto(uid: String, jpeg: ByteArray): String {
        val ref = storage.reference.child(ProfilePhotoPaths.path(uid, UUID.randomUUID().toString()))
        val metadata = StorageMetadata.Builder()
            .setContentType("image/jpeg")
            .setCacheControl("public, max-age=31536000")
            .build()
        try {
            ref.putBytes(jpeg, metadata).await()
            return ref.downloadUrl.await().toString()
        } catch (error: StorageException) {
            throw IOException(uploadMessage(error), error)
        }
    }

    private fun uploadMessage(error: StorageException): String = when (error.errorCode) {
        StorageException.ERROR_NOT_AUTHENTICATED, StorageException.ERROR_NOT_AUTHORIZED ->
            "You don't have permission to upload this profile photo."
        StorageException.ERROR_QUOTA_EXCEEDED -> "Storage is full right now. Try again later."
        StorageException.ERROR_RETRY_LIMIT_EXCEEDED -> "Upload timed out. Check your connection and try again."
        else -> "Upload failed. Check your connection and try again."
    }

    /** Points the profile and the public card at a new photo; null removes it. */
    suspend fun setPhotoURL(uid: String, photoURL: String?) {
        val fields = ProfileFields.photoUpdate(photoURL ?: FieldValue.delete(), FieldValue.serverTimestamp())
        val batch = db.batch()
        batch.update(db.collection("users").document(uid), fields)
        batch.update(db.collection("publicProfiles").document(uid), fields)
        batch.commit().await()
    }

    /** Deletes a photo that is no longer used. If that fails, only an unused file is left behind. */
    suspend fun deleteProfilePhoto(uid: String, downloadURL: String) {
        val path = ProfilePhotoPaths.ownPath(uid, downloadURL) ?: return
        try {
            storage.reference.child(path).delete().await()
        } catch (_: StorageException) {
        }
    }

    /** Counts a reaction this person added, for the order of their quick reactions on all their devices. */
    suspend fun countReaction(uid: String, tapback: Tapback) {
        db.collection("users").document(uid).update(
            // A FieldPath, because some emoji, such as "*️⃣", aren't allowed in a field name in a string.
            FieldPath.of("reactionCounts", tapback.wireValue),
            FieldValue.increment(1L),
            "updatedAt",
            FieldValue.serverTimestamp(),
        ).await()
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
        "${PhoneNumberNormalizer.prettyE164(phone)} is not on Yak Yak yet."

    private companion object {
        /** As long as the server function may run. */
        const val DELETE_TIMEOUT_SECONDS = 120L
    }
}
