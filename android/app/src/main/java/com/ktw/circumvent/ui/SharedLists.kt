package com.ktw.circumvent.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.data.SharedListRepository
import com.ktw.circumvent.data.isPermissionDenied
import com.ktw.circumvent.data.keepListening
import com.ktw.circumvent.model.SharedList
import com.ktw.circumvent.model.SharedListItem
import com.ktw.circumvent.model.SharedListLink
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** What a screen of shared lists, or of one list's items, shows. */
data class SharedListContent<T>(
    /** Null until something is known. */
    val elements: List<T>? = null,
    /** Reading fails. It is retried, and [elements] keeps what it had. */
    val problem: String? = null,
)

/** The chat's shared lists while they are open, or only one of them when opened from a thread line. */
class SharedLists(link: SharedListLink?, private val source: SharedListSource) {
    /** Null when only one list was opened: Back then returns to the chat. */
    val all: AllSharedLists? = if (link == null) AllSharedLists(source) else null

    /** The list that is open. */
    var open by mutableStateOf(link?.let { OpenSharedList(it, source) })
        private set

    fun openList(list: SharedList) {
        open?.stop()
        open = OpenSharedList(SharedListLink(list.id, list.title), source)
    }

    /** Goes back one screen. False when there is none left. */
    fun back(): Boolean {
        if (all == null || open == null) return false
        open?.stop()
        open = null
        return true
    }

    fun stop() {
        open?.stop()
        all?.stop()
    }
}

/** All of the chat's lists. */
class AllSharedLists(private val source: SharedListSource) {
    var content by mutableStateOf(SharedListContent<SharedList>())
        private set
    var error by mutableStateOf<String?>(null)
        private set
    private val job = source.listen(source.repository.observeLists(source.chatId)) { content = it(content) }

    fun create(title: String) {
        val entry = SharedList.entry(title, SharedList.MAX_TITLE_LENGTH) ?: return
        source.change("create the list", { error = it }) { createList(source.chatId, entry, source.uid) }
    }

    fun delete(list: SharedList) =
        source.change("delete the list", { error = it }) { deleteList(source.chatId, list.id) }

    fun stop() = job.cancel()
}

/** One list, with its items. */
class OpenSharedList(val link: SharedListLink, private val source: SharedListSource) {
    var content by mutableStateOf(SharedListContent<SharedListItem>())
        private set
    var isDeleted by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    private val jobs = listOf(
        source.listen(source.repository.observeItems(source.chatId, link.id)) { content = it(content) },
        source.scope.launch {
            source.repository.observeExists(source.chatId, link.id).keepListening().collect { isDeleted = !it }
        },
    )

    fun add(text: String) {
        val entry = SharedList.entry(text, SharedListItem.MAX_TEXT_LENGTH) ?: return
        source.change("add that item", { error = it }) { addItem(source.chatId, link.id, entry, source.uid) }
    }

    fun toggle(item: SharedListItem) = source.change("change that item", { error = it }) {
        setDone(!item.isDone, source.chatId, link.id, item.id, source.uid)
    }

    fun remove(item: SharedListItem) =
        source.change("remove that item", { error = it }) { removeItem(source.chatId, link.id, item.id) }

    fun stop() = jobs.forEach { it.cancel() }
}

/** Where the lists of one chat come from, and who changes them. */
class SharedListSource(
    val chatId: String,
    val uid: String,
    val scope: CoroutineScope,
    val repository: SharedListRepository = SharedListRepository(),
) {
    fun <T> listen(
        readings: Flow<Reading<List<T>>>,
        update: ((SharedListContent<T>) -> SharedListContent<T>) -> Unit,
    ): Job = scope.launch {
        readings.keepListening { problem -> update { it.copy(problem = problem) } }
            .collect { elements -> update { SharedListContent(elements) } }
    }

    fun change(what: String, onError: (String?) -> Unit, write: suspend SharedListRepository.() -> Unit) {
        onError(null)
        scope.launch {
            // Leaving the chat meanwhile must not leave a list half deleted.
            withContext(NonCancellable) {
                runCatching { repository.write() }.onFailure { onError(errorText(what, it.isPermissionDenied)) }
            }
        }
    }

    /** A refusal is said the same way whoever blocked whom, so nobody is told they were blocked. */
    private fun errorText(what: String, denied: Boolean): String =
        if (denied) {
            "You can't change lists in this chat right now."
        } else {
            "Couldn't $what. Check your connection and try again."
        }
}
