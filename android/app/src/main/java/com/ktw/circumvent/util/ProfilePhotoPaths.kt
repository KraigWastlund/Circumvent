package com.ktw.circumvent.util

import java.net.URLDecoder

/** Where profile photos are kept in Firebase Storage. */
object ProfilePhotoPaths {
    private val downloadUrl = Regex("^https://[^/]+/v0/b/[^/]+/o/([^?#]+)")

    fun path(uid: String, objectId: String): String = "${folder(uid)}$objectId.jpg"

    /** The Storage path of [downloadUrl], or null unless it is one of [uid]'s own profile photos. */
    fun ownPath(uid: String, downloadUrl: String): String? {
        val encoded = this.downloadUrl.find(downloadUrl)?.groupValues?.get(1) ?: return null
        val path = try {
            URLDecoder.decode(encoded.replace("+", "%2B"), "UTF-8")
        } catch (_: IllegalArgumentException) {
            return null
        }
        return path.takeIf { it.startsWith(folder(uid)) && ".." !in it }
    }

    private fun folder(uid: String) = "profilePhotos/$uid/"
}
