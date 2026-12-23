package com.ktw.circumvent.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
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
                    TextButton(onClick = { viewModel.create(displayName) }, enabled = state.recipients.isNotEmpty() && !state.isWorking) {
                        Text("Start")
                    }
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .padding(16.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                OutlinedTextField(
                    value = state.phoneInput,
                    onValueChange = viewModel::onPhoneChanged,
                    label = { Text("Phone number") },
                    modifier = Modifier.weight(1f),
                    singleLine = true,
                )
                Button(onClick = viewModel::addRecipient, modifier = Modifier.padding(start = 8.dp), enabled = !state.isWorking) {
                    Text("Add")
                }
            }
            OutlinedTextField(
                value = state.groupName,
                onValueChange = viewModel::onGroupNameChanged,
                label = { Text("Group name (optional)") },
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 12.dp),
            )
            state.error?.let {
                Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 8.dp))
            }
            LazyColumn(Modifier.padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(state.recipients, key = { it.uid }) { recipient ->
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Column {
                            Text(recipient.displayName)
                            Text(
                                PhoneNumberNormalizer.prettyE164(recipient.e164),
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        TextButton(onClick = { viewModel.removeRecipient(recipient.uid) }) { Text("Remove") }
                    }
                }
            }
        }
    }
}
