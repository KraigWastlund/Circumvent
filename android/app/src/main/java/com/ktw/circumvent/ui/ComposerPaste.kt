package com.ktw.circumvent.ui

import android.content.ContentResolver
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.content.ReceiveContentListener
import androidx.compose.foundation.content.TransferableContent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.platform.LocalContext
import com.ktw.circumvent.data.PastedPhotos
import com.ktw.circumvent.util.MediaException
import com.ktw.circumvent.util.PastedContent
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Pictures pasted into the message box. Android allows reading them for as long as [grant] is kept. */
class PastedPictures(val addresses: List<String>, val grant: Any)

/**
 * Takes what is pasted into the message box, inserted from the keyboard or dropped on it. Returns
 * what it leaves to the box, which pastes the text in it.
 */
@OptIn(ExperimentalFoundationApi::class)
internal class ComposerContentListener(
    private val resolver: ContentResolver,
    private val onText: () -> Unit,
    private val onPictures: (PastedPictures) -> Unit,
) : ReceiveContentListener {
    override fun onReceive(transferableContent: TransferableContent): TransferableContent? {
        val content = read(transferableContent)
        val pictures = content.pictures
        if (pictures.isNotEmpty()) {
            onPictures(PastedPictures(pictures, grant = transferableContent))
            return null
        }
        if (content.hasText) onText()
        return transferableContent
    }

    private fun read(content: TransferableContent): PastedContent {
        val clip = content.clipEntry.clipData
        val description = content.clipMetadata.clipDescription
        return PastedContent(
            items = List(clip.itemCount) { index ->
                val item = clip.getItemAt(index)
                PastedContent.Item(
                    text = item.text,
                    uri = item.uri?.toString(),
                    type = item.uri?.let { uri -> runCatching { resolver.getType(uri) }.getOrNull() },
                )
            },
            clipTypes = List(description.mimeTypeCount, description::getMimeType),
        )
    }
}

/** Gets pasted pictures ready. [onPhoto] gets a source for `MediaOutbox.send` for each, in order. */
@Composable
fun rememberPictureReceiver(onPhoto: (String) -> Unit, onError: (String) -> Unit): (PastedPictures) -> Unit {
    val context = LocalContext.current.applicationContext
    val scope = rememberCoroutineScope()
    val currentOnPhoto by rememberUpdatedState(onPhoto)
    val currentOnError by rememberUpdatedState(onError)
    return remember(context, scope) {
        val photos = PastedPhotos.from(context)
        // Keeps the grants from being garbage collected, which would end them.
        val reading = mutableSetOf<PastedPictures>()
        val receive: (PastedPictures) -> Unit = { pictures ->
            reading += pictures
            scope.launch {
                // Leaving the chat doesn't stop a send.
                withContext(NonCancellable) {
                    val sources = pictures.addresses.map { address -> photos.copy(address)?.also(currentOnPhoto) }
                    if (null in sources) currentOnError(MediaException.unreadable().message.orEmpty())
                }
            }.invokeOnCompletion { reading -= pictures }
        }
        receive
    }
}
