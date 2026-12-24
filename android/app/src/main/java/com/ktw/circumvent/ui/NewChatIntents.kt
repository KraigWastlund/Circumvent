package com.ktw.circumvent.ui

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.ContactsContract
import android.provider.ContactsContract.CommonDataKinds.Phone
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import com.ktw.circumvent.util.ContactPick
import com.ktw.circumvent.util.ContactRow
import com.ktw.circumvent.util.InviteMessage
import com.ktw.circumvent.util.Invitee
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * The phone's own contact picker. It runs outside the app and lends us only what was picked, so
 * there is no Contacts permission. Android 17 can pick several people at once; before that, the
 * picker gives one phone number each time.
 */
object ContactPicker {
    // ContactsPickerSessionContract, new in API 37. Spelled out because we compile against 35.
    private const val ANDROID_17 = 37
    private const val ACTION_PICK_CONTACTS = "android.provider.action.PICK_CONTACTS"
    private const val EXTRA_REQUESTED_DATA_FIELDS = "android.provider.extra.PICK_CONTACTS_REQUESTED_DATA_FIELDS"

    /** Opens the picker with [launch]. False when the phone has no contacts app. */
    fun open(launch: (Intent) -> Unit): Boolean {
        val onePhone = Intent(Intent.ACTION_PICK).setType(Phone.CONTENT_TYPE)
        val severalPeople = Intent(ACTION_PICK_CONTACTS)
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            .putStringArrayListExtra(EXTRA_REQUESTED_DATA_FIELDS, arrayListOf(Phone.CONTENT_ITEM_TYPE))
        val choices = if (Build.VERSION.SDK_INT >= ANDROID_17) listOf(severalPeople, onePhone) else listOf(onePhone)
        return choices.any { opens(it, launch) }
    }

    /** Reads what was picked. The loan is temporary, so do this right away. */
    suspend fun read(context: Context, picked: Uri): List<ContactPick> = withContext(Dispatchers.IO) {
        val columns = arrayOf(
            ContactsContract.Contacts.LOOKUP_KEY,
            ContactsContract.Contacts.DISPLAY_NAME_PRIMARY,
            Phone.NUMBER,
            Phone.TYPE,
        )
        val rows = mutableListOf<ContactRow>()
        val cursor = checkNotNull(context.contentResolver.query(picked, columns, null, null, null))
        cursor.use {
            while (it.moveToNext()) {
                val number = it.getString(2) ?: continue
                rows += ContactRow(
                    contactKey = it.getString(0) ?: number,
                    name = it.getString(1),
                    number = number,
                    isMobile = it.getInt(3) == Phone.TYPE_MOBILE,
                )
            }
        }
        ContactPick.fromRows(rows)
    }
}

/** Returns what opens the contact picker. It answers false when the phone has no contacts app. */
@Composable
fun rememberContactPicker(onPicked: (Uri) -> Unit): () -> Boolean {
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val picked = result.data?.data
        if (result.resultCode == Activity.RESULT_OK && picked != null) onPicked(picked)
    }
    return { ContactPicker.open(picker::launch) }
}

/**
 * Opens the messaging app with the invitation filled in; the person taps Send themselves. Without a
 * messaging app, offers the same text to other apps. False when nothing could open.
 */
fun openInvite(context: Context, invitee: Invitee): Boolean {
    val message = Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:${invitee.e164}"))
        .putExtra("sms_body", InviteMessage.TEXT)
    val share = Intent.createChooser(
        Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, InviteMessage.TEXT),
        null,
    )
    return listOf(message, share).any { opens(it, context::startActivity) }
}

private fun opens(intent: Intent, launch: (Intent) -> Unit): Boolean = try {
    launch(intent)
    true
} catch (_: ActivityNotFoundException) {
    false
}
