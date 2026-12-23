package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.model.UserProfile
import com.ktw.circumvent.ui.SessionState
import com.ktw.circumvent.util.PhotoCrop
import com.ktw.circumvent.util.ProfilePhotoPaths
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ProfilePhotoTest {
    @Test
    fun aNewCropIsTheMiddleOfThePhoto() {
        assertEquals(PhotoCrop.Square(500, 0, 1000), PhotoCrop(2000, 1000).withDiameter(400f).square())
        assertEquals(PhotoCrop.Square(0, 500, 1000), PhotoCrop(1000, 2000).withDiameter(400f).square())
    }

    @Test
    fun draggingStopsAtTheEdgeOfThePhoto() {
        val crop = PhotoCrop(2000, 1000).withDiameter(400f)
        assertEquals(PhotoCrop.Square(250, 0, 1000), crop.transformed(100f, 50f, 1f).square())
        assertEquals(PhotoCrop.Square(0, 0, 1000), crop.transformed(9_999f, 0f, 1f).square())
        assertEquals(PhotoCrop.Square(1000, 0, 1000), crop.transformed(-9_999f, 0f, 1f).square())
    }

    @Test
    fun zoomStaysBetweenFillingTheCircleAndFourTimes() {
        val crop = PhotoCrop(1000, 1000).withDiameter(400f)
        assertEquals(PhotoCrop.Square(250, 250, 500), crop.transformed(0f, 0f, 2f).square())
        assertEquals(250, crop.transformed(0f, 0f, 100f).square().side)
        assertEquals(PhotoCrop.Square(0, 0, 1000), crop.transformed(0f, 0f, 0.1f).square())
    }

    @Test
    fun zoomingKeepsThePointUnderTheFingers() {
        // The circle's right edge is the photo's right edge, and still is after zooming there.
        val crop = PhotoCrop(1000, 1000).withDiameter(400f).transformed(0f, 0f, 2f, aroundX = 200f)
        assertEquals(PhotoCrop.Square(500, 250, 500), crop.square())
    }

    @Test
    fun anotherScreenSizeKeepsTheCrop() {
        val crop = PhotoCrop(2000, 1000).withDiameter(400f).transformed(30f, 10f, 2f)
        assertEquals(crop.square(), crop.withDiameter(800f).square())
    }

    @Test
    fun onlyOwnPhotosHaveAPathToDelete() {
        val base = "https://firebasestorage.googleapis.com/v0/b/app.appspot.com/o/"
        val url = "${base}profilePhotos%2Falice%2Fabc-1.jpg?alt=media&token=t"
        assertEquals(ProfilePhotoPaths.path("alice", "abc-1"), ProfilePhotoPaths.ownPath("alice", url))
        assertNull(ProfilePhotoPaths.ownPath("bob", url))
        assertNull(ProfilePhotoPaths.ownPath("alice", "${base}profilePhotos%2Falice%2F..%2Fbob%2Fa.jpg"))
        assertNull(ProfilePhotoPaths.ownPath("alice", "${base}profilePhotos%2Falice%2F%zz.jpg"))
        assertNull(ProfilePhotoPaths.ownPath("alice", "https://example.com/alice.jpg"))
    }

    @Test
    fun publicProfilesHaveAPhoto() {
        val data = mapOf("displayName" to "Bob", "avatarColor" to "#2E6150", "photoURL" to PHOTO)
        assertEquals(PHOTO, FirestoreMapper.publicProfile("bob", data)?.photoURL)
        assertNull(FirestoreMapper.publicProfile("bob", data - "photoURL")?.photoURL)
    }

    @Test
    fun yourOwnPhotoComesFromYourProfile() {
        val old = PublicProfile("alice", "Alice", "#2E6150", updatedAtEpochMs = 1L)
        val session = SessionState(
            uid = "alice",
            profile = UserProfile(
                "alice", "+15550100100", "Alice", "#2E6150", PHOTO, createdAtEpochMs = 1L, updatedAtEpochMs = 2L,
            ),
            publicProfiles = mapOf("alice" to old, "bob" to old.copy(uid = "bob")),
        )
        assertEquals(PHOTO, session.profileFor("alice")?.photoURL)
        assertNull(session.profileFor("bob")?.photoURL)
        assertNull(session.profileFor(null))
    }

    private companion object {
        const val PHOTO = "https://example.com/photo.jpg"
    }
}
