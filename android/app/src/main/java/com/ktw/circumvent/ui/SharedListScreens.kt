package com.ktw.circumvent.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.AddCircle
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.SharedList
import com.ktw.circumvent.model.SharedListItem

/** The chat's shared lists, or the one that is open. [onClose] leaves them. */
@Composable
internal fun SharedListsScreen(lists: SharedLists, session: SessionState, chat: Chat?, onClose: () -> Unit) {
    val onBack = { if (!lists.back()) onClose() }
    // The phone's Back button goes back one screen, not out of the chat.
    BackHandler(onBack = onBack)
    // Above the choice of screen, so coming back from a list finds the same place.
    val listState = rememberLazyListState()
    val open = lists.open
    if (open != null) {
        key(open) { SharedListScreen(open, session, chat, onBack) }
    } else {
        lists.all?.let { AllSharedListsScreen(it, listState, onOpen = lists::openList, onBack = onBack) }
    }
}

@Composable
private fun AllSharedListsScreen(
    all: AllSharedLists,
    listState: LazyListState,
    onOpen: (SharedList) -> Unit,
    onBack: () -> Unit,
) {
    var isNaming by rememberSaveable { mutableStateOf(false) }
    var deleteTarget by remember { mutableStateOf<SharedList?>(null) }

    if (isNaming) {
        NewListDialog(
            onCreate = {
                isNaming = false
                all.create(it)
            },
            onDismiss = { isNaming = false },
        )
    }
    deleteTarget?.let { list ->
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            title = { Text("Delete \"${list.title}\"?") },
            text = { Text("This deletes the list and its items for everyone in this chat.") },
            confirmButton = {
                TextButton(onClick = {
                    deleteTarget = null
                    all.delete(list)
                }) {
                    Text("Delete", color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { deleteTarget = null }) { Text("Cancel") }
            },
        )
    }

    SharedListScaffold(
        title = "Lists",
        onBack = onBack,
        actions = {
            IconButton(onClick = { isNaming = true }) { Icon(Icons.Filled.Add, contentDescription = "New list") }
        },
    ) {
        ErrorLine(all.error)
        SharedListContentBox(all.content) { lists ->
            if (lists.isEmpty()) {
                CenteredMessage(
                    "No Lists",
                    "Make a list, such as groceries, that everyone in this chat can add to and check off.",
                ) {
                    OutlinedButton(onClick = { isNaming = true }, modifier = Modifier.padding(top = 16.dp)) {
                        Text("New List")
                    }
                }
                return@SharedListContentBox
            }
            KeepPlace(listState, lists)
            LazyColumn(Modifier.fillMaxSize(), state = listState) {
                items(lists, key = { it.id }) { list ->
                    Row(
                        Modifier
                            .animateItem()
                            .fillMaxWidth()
                            .clickable { onOpen(list) }
                            .heightIn(min = 56.dp)
                            .padding(start = 16.dp, end = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(
                            Icons.Outlined.Checklist,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.primary,
                        )
                        Text(list.title, Modifier.weight(1f).padding(horizontal = 16.dp, vertical = 8.dp))
                        IconButton(onClick = { deleteTarget = list }) {
                            Icon(
                                Icons.Outlined.Delete,
                                contentDescription = "Delete ${list.title}",
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun NewListDialog(onCreate: (String) -> Unit, onDismiss: () -> Unit) {
    var title by rememberSaveable { mutableStateOf("") }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    val create = { if (title.isNotBlank()) onCreate(title) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("New List") },
        text = {
            Column {
                Text("Everyone in this chat can see and change it.")
                OutlinedTextField(
                    value = title,
                    onValueChange = { title = it },
                    label = { Text("Name, such as Groceries") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(
                        capitalization = KeyboardCapitalization.Sentences,
                        imeAction = ImeAction.Done,
                    ),
                    keyboardActions = KeyboardActions(onDone = { create() }),
                    modifier = Modifier.fillMaxWidth().padding(top = 16.dp).focusRequester(focus),
                )
            }
        },
        confirmButton = {
            TextButton(onClick = create, enabled = title.isNotBlank()) { Text("Create") }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("Cancel") }
        },
    )
}

/** One shared list: add items at the top, tap to check off. */
@Composable
private fun SharedListScreen(list: OpenSharedList, session: SessionState, chat: Chat?, onBack: () -> Unit) {
    SharedListScaffold(title = list.link.title, onBack = onBack) {
        if (list.isDeleted) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CenteredMessage("List Deleted", "Someone in this chat deleted this list.")
            }
            return@SharedListScaffold
        }
        ErrorLine(list.error)
        SharedListContentBox(list.content) { items ->
            val listState = rememberLazyListState()
            KeepPlace(listState, items)
            Column(Modifier.fillMaxSize()) {
                AddItemField(onAdd = {
                    list.add(it)
                    // The new item goes to the top.
                    listState.requestScrollToItem(0)
                })
                if (items.isEmpty()) {
                    Text(
                        "Nothing on this list yet.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }
                LazyColumn(Modifier.fillMaxSize(), state = listState) {
                    items(items, key = { it.id }) { item ->
                        ItemRow(
                            item,
                            doneByName = when (item.doneBy) {
                                null -> null
                                session.uid -> "you"
                                else -> session.profileIn(chat, item.doneBy)?.displayName
                            },
                            onToggle = { list.toggle(item) },
                            onRemove = { list.remove(item) },
                            modifier = Modifier.animateItem(),
                        )
                    }
                }
            }
        }
    }
}

/** Keeps the keyboard up, so several items can be typed in a row. */
@Composable
private fun AddItemField(onAdd: (String) -> Unit) {
    var text by rememberSaveable { mutableStateOf("") }
    val add = {
        if (text.isNotBlank()) {
            onAdd(text)
            text = ""
        }
    }
    OutlinedTextField(
        value = text,
        onValueChange = { text = it },
        label = { Text("Add an item") },
        singleLine = true,
        keyboardOptions = KeyboardOptions(
            capitalization = KeyboardCapitalization.Sentences,
            imeAction = ImeAction.Done,
        ),
        keyboardActions = KeyboardActions(onDone = { add() }),
        trailingIcon = {
            IconButton(
                onClick = add,
                enabled = text.isNotBlank(),
                colors = IconButtonDefaults.iconButtonColors(contentColor = MaterialTheme.colorScheme.primary),
            ) {
                Icon(Icons.Filled.AddCircle, contentDescription = "Add item")
            }
        },
        modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 8.dp),
    )
}

@Composable
private fun ItemRow(
    item: SharedListItem,
    doneByName: String?,
    onToggle: () -> Unit,
    onRemove: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val quiet = MaterialTheme.colorScheme.onSurfaceVariant
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier
                .weight(1f)
                .toggleable(value = item.isDone, role = Role.Checkbox, onValueChange = { onToggle() })
                .heightIn(min = 52.dp)
                .padding(start = 16.dp, top = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                if (item.isDone) Icons.Filled.CheckCircle else Icons.Outlined.RadioButtonUnchecked,
                contentDescription = null,
                tint = if (item.isDone) MaterialTheme.colorScheme.primary else quiet,
            )
            Column(Modifier.padding(start = 16.dp)) {
                Text(
                    item.text,
                    color = if (item.isDone) quiet else MaterialTheme.colorScheme.onSurface,
                    textDecoration = if (item.isDone) TextDecoration.LineThrough else null,
                )
                if (item.isDone && doneByName != null) {
                    Text("Checked off by $doneByName", style = MaterialTheme.typography.bodySmall, color = quiet)
                }
            }
        }
        IconButton(onClick = onRemove, modifier = Modifier.padding(end = 4.dp)) {
            Icon(Icons.Outlined.Close, contentDescription = "Remove ${item.text}", tint = quiet)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SharedListScaffold(
    title: String,
    onBack: () -> Unit,
    actions: @Composable () -> Unit = {},
    content: @Composable ColumnScope.() -> Unit,
) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = { actions() },
            )
        },
    ) { padding ->
        Column(
            Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding(),
            content = content,
        )
    }
}

/** The loading and offline states both list screens share. */
@Composable
private fun <T> SharedListContentBox(content: SharedListContent<T>, loaded: @Composable (List<T>) -> Unit) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val elements = content.elements
        when {
            elements != null -> loaded(elements)
            // It keeps trying by itself.
            content.problem != null -> LoadingMessage("Couldn't load. Waiting for connection…")
            else -> LoadingMessage("Loading…")
        }
    }
}

@Composable
private fun ErrorLine(error: String?) {
    if (error == null) return
    Text(
        error,
        color = MaterialTheme.colorScheme.error,
        modifier = Modifier
            .padding(horizontal = 16.dp, vertical = 8.dp)
            .semantics { liveRegion = LiveRegionMode.Polite },
    )
}

/**
 * Keeps the list scrolled where it is when [items] change. By itself it would follow the row at the
 * top: down to the bottom when that is checked off, and away from one added above it.
 */
@Composable
private fun KeepPlace(listState: LazyListState, items: List<*>) {
    val shown = remember(listState) { arrayOf(items) }
    // After this composition but before the new rows are laid out.
    SideEffect {
        if (shown[0] !== items) {
            shown[0] = items
            listState.requestScrollToItem(listState.firstVisibleItemIndex, listState.firstVisibleItemScrollOffset)
        }
    }
}
