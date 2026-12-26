package com.ktw.circumvent.ui

import android.text.format.DateFormat
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.outlined.Cake
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.data.keepListening
import com.ktw.circumvent.model.Birthday
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.util.BirthdayDates
import kotlinx.coroutines.flow.Flow
import java.time.Instant
import java.time.LocalDate
import java.time.MonthDay
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/** Settings > My Birthday. Nothing is kept or shared until Save. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MyBirthdayScreen(
    session: SessionState,
    birthdays: Flow<Reading<List<Birthday>>>,
    titleFor: (Chat) -> String,
    onSave: (Birthday) -> Unit,
    onDelete: (Birthday) -> Unit,
    onBack: () -> Unit,
) {
    // Null until it's known whether there is one, or a second one could be added.
    var loaded by remember { mutableStateOf<List<Birthday>?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(birthdays) {
        birthdays.keepListening { problem = it }.collect { loaded = it }
    }
    val saved = loaded?.firstOrNull()

    // Null until touched.
    var editedDate by rememberSaveable { mutableStateOf<MonthDay?>(null) }
    var editedReminder by rememberSaveable { mutableStateOf<Birthday.Reminder?>(null) }
    var editedChats by rememberSaveable { mutableStateOf<Set<String>?>(null) }
    val edited = (editedDate ?: saved?.date)?.let { date ->
        val start = saved ?: Birthday(date = date)
        start.copy(
            date = date,
            reminder = editedReminder ?: start.reminder,
            sharedWith = editedChats ?: start.sharedWith,
        )
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("My Birthday") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    TextButton(
                        onClick = {
                            edited?.let(onSave)
                            onBack()
                        },
                        enabled = loaded != null && edited != null && edited != saved,
                    ) { Text("Save") }
                },
            )
        },
    ) { padding ->
        if (loaded == null) {
            Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) {
                val detail = problem
                if (detail != null) {
                    CenteredMessage(
                        "Couldn't load your birthday",
                        "The app will keep retrying on its own.\n\n$detail",
                    )
                } else {
                    LoadingMessage("Loading…")
                }
            }
            return@Scaffold
        }
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp),
        ) {
            BirthdayRow(edited?.date, onPick = { editedDate = it })
            if (edited != null) {
                ReminderSection(edited, onPick = { editedReminder = it })
                SharingSection(
                    chats = shareableChats(session, saved),
                    sharedWith = edited.sharedWith,
                    titleFor = titleFor,
                    onChange = { editedChats = it },
                )
            }
            if (saved != null) {
                ConfirmedRow(
                    label = "Delete Birthday",
                    question = "Delete your birthday?",
                    detail = if (saved.sharedWith.isEmpty()) {
                        "You won't get a reminder anymore."
                    } else {
                        "It's deleted for everyone you shared it with."
                    },
                    action = "Delete",
                    enabled = true,
                    onConfirm = {
                        onDelete(saved)
                        onBack()
                    },
                )
            }
        }
    }
}

/** The month and day; tapping it opens the date picker. */
@Composable
private fun BirthdayRow(date: MonthDay?, onPick: (MonthDay) -> Unit) {
    var isPicking by rememberSaveable { mutableStateOf(false) }
    SettingsSection("Birthday", footer = "Only the month and day are saved, not the year.") {
        SettingsRow(
            date?.let { monthAndDay(it) } ?: "Choose a date",
            Icons.Outlined.Cake,
            isEditable = true,
        ) { isPicking = true }
    }
    if (isPicking) {
        BirthdayPickerDialog(
            date,
            onPick = {
                isPicking = false
                onPick(it)
            },
            onDismiss = { isPicking = false },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BirthdayPickerDialog(date: MonthDay?, onPick: (MonthDay) -> Unit, onDismiss: () -> Unit) {
    val today = remember { LocalDate.now() }
    // Any year will do, so people can also pick the day they were born.
    val state = rememberDatePickerState(
        initialSelectedDateMillis = date?.let { BirthdayDates.toPicker(it, today) },
        yearRange = BirthdayDates.FIRST_YEAR..today.year,
    )
    val picked = state.selectedDateMillis?.let(BirthdayDates::fromPicker)
    DatePickerDialog(
        onDismissRequest = onDismiss,
        confirmButton = {
            TextButton(onClick = { picked?.let(onPick) }, enabled = picked != null) { Text("OK") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    ) {
        DatePicker(
            state = state,
            // A phone on its side is too short for a whole month.
            modifier = Modifier.verticalScroll(rememberScrollState()),
            title = { Text("Birthday", Modifier.padding(start = 24.dp, end = 12.dp, top = 16.dp)) },
            // Without the year, which isn't saved.
            headline = {
                Text(
                    picked?.let { monthAndDay(it) } ?: "Choose a date",
                    Modifier.padding(start = 24.dp, end = 12.dp, bottom = 12.dp),
                )
            },
        )
    }
}

@Composable
private fun ReminderSection(birthday: Birthday, onPick: (Birthday.Reminder) -> Unit) {
    val next = birthday.nextReminder(Instant.now()).atZone(ZoneId.systemDefault())
        .format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.LONG, FormatStyle.SHORT))
    SettingsSection("Reminder", footer = "Next reminder: $next") {
        Column(Modifier.selectableGroup()) {
            Birthday.Reminder.entries.forEach { reminder ->
                val isSelected = reminder == birthday.reminder
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .selectable(isSelected, role = Role.RadioButton) { onPick(reminder) }
                        .heightIn(min = 48.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    RadioButton(selected = isSelected, onClick = null)
                    Text(reminder.label, style = MaterialTheme.typography.bodyLarge)
                }
            }
        }
    }
}

/** A switch for each chat. All start off: nothing is shared until this person says so. */
@Composable
private fun SharingSection(
    chats: List<Chat>,
    sharedWith: Set<String>,
    titleFor: (Chat) -> String,
    onChange: (Set<String>) -> Unit,
) {
    SettingsSection(
        "Share with",
        footer = if (sharedWith.isEmpty()) {
            "Only you see it and get the reminder. Turn on a chat to share it there."
        } else {
            "Everyone in these chats can see it, but only you can change it. " +
                "They get the reminder too, unless they muted the chat."
        },
    ) {
        chats.forEach { chat ->
            val isShared = chat.id in sharedWith
            SettingsSwitchRow(
                titleFor(chat),
                isShared,
                enabled = isShared || sharedWith.size < Birthday.MAX_SHARED_CHATS,
            ) { isOn -> onChange(if (isOn) sharedWith + chat.id else sharedWith - chat.id) }
        }
    }
}

/**
 * Without 1:1 chats with someone this person blocked: nothing can be added there. Chats it's
 * already shared with stay, to be turned off.
 */
internal fun shareableChats(session: SessionState, saved: Birthday?): List<Chat> = session.chats.filter { chat ->
    chat.isGroup || chat.id in saved?.sharedWith.orEmpty() || chat.memberIds.none { it in session.blockedUids }
}

/** "December 23", in the phone's language. */
@Composable
private fun monthAndDay(date: MonthDay): String {
    val locale = LocalConfiguration.current.locales[0]
    return remember(date, locale) {
        date.format(DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, "MMMMd"), locale))
    }
}
