package com.ktw.circumvent.ui

import android.app.Activity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.ktw.circumvent.util.PhoneNumberNormalizer

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NewChatScreen(
    uid: String,
    phone: String,
    displayName: String?,
    onBack: () -> Unit,
    onCreated: (String) -> Unit,
    viewModel: NewChatViewModel = viewModel(factory = NewChatViewModel.factory(uid, phone)),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val contactPicker = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val picked = result.data?.data
        if (result.resultCode == Activity.RESULT_OK && picked != null) {
            val appContext = context.applicationContext
            viewModel.addContacts { ContactPicker.read(appContext, picked) }
        }
    }
    LaunchedEffect(state.createdChatId) {
        state.createdChatId?.let(onCreated)
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("New chat") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    TextButton(onClick = { viewModel.create(displayName) }, enabled = state.canStart) {
                        Text("Start")
                    }
                },
            )
        },
    ) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            item(key = "contacts") {
                OutlinedButton(
                    onClick = {
                        if (!ContactPicker.open(contactPicker::launch)) {
                            viewModel.showError("Couldn't open Contacts. Type the number in instead.")
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                    enabled = !state.isWorking,
                ) {
                    Text("Choose from Contacts")
                }
            }
            item(key = "phone") {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(
                        value = state.phoneInput,
                        onValueChange = viewModel::onPhoneChanged,
                        label = { Text("Phone number") },
                        modifier = Modifier.weight(1f),
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
                    )
                    Button(
                        onClick = viewModel::addTypedNumber,
                        modifier = Modifier.padding(start = 8.dp),
                        enabled = !state.isWorking && state.phoneInput.isNotBlank(),
                    ) {
                        Text("Add")
                    }
                }
            }
            state.error?.let { error ->
                item(key = "error") { Text(error, color = MaterialTheme.colorScheme.error) }
            }
            items(state.people.recipients, key = { "recipient-${it.uid}" }) { recipient ->
                PersonRow(recipient.displayName, PhoneNumberNormalizer.prettyE164(recipient.e164)) {
                    TextButton(onClick = { viewModel.removeRecipient(recipient.uid) }, enabled = !state.isWorking) {
                        Text("Remove")
                    }
                }
            }
            if (state.people.invitees.isNotEmpty()) {
                item(key = "invitees") {
                    Column(Modifier.padding(top = 8.dp)) {
                        Text("Not on Yak Yak yet", style = MaterialTheme.typography.titleSmall)
                        Text(
                            "They won't be in this chat. You can invite them to a group after they join.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
            items(state.people.invitees, key = { "invitee-${it.e164}" }) { invitee ->
                PersonRow(
                    name = invitee.label,
                    phone = PhoneNumberNormalizer.prettyE164(invitee.e164).takeIf { invitee.name != null },
                ) {
                    TextButton(onClick = { viewModel.removeInvitee(invitee.e164) }, enabled = !state.isWorking) {
                        Text("Remove")
                    }
                    Button(
                        onClick = {
                            if (!openInvite(context, invitee)) {
                                viewModel.showError("There's no app on this phone to send the invite with.")
                            }
                        },
                        modifier = Modifier.semantics { contentDescription = "Invite ${invitee.label}" },
                    ) {
                        Text("Invite")
                    }
                }
            }
            item(key = "group") {
                OutlinedTextField(
                    value = state.groupName,
                    onValueChange = viewModel::onGroupNameChanged,
                    label = { Text("Group name (optional)") },
                    supportingText = {
                        Text(
                            if (state.people.recipients.size > 1) {
                                "Leave blank to name the group after its members. People join when they accept your invite."
                            } else {
                                "Leave blank for a one-on-one chat, or add a name to start a group. " +
                                    "People join a group when they accept your invite."
                            },
                        )
                    },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

@Composable
private fun PersonRow(name: String, phone: String?, actions: @Composable RowScope.() -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(name)
            phone?.let { Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant) }
        }
        actions()
    }
}
