package com.ktw.circumvent.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.util.AccountDeletion

/**
 * Replaces the app while the account is being deleted, and stays until it's done or, if nothing
 * was deleted yet, until the user changes their mind.
 */
@Composable
fun AccountDeletionScreen(
    session: SessionState,
    onDelete: () -> Unit,
    onCancel: () -> Unit,
    onSignOut: () -> Unit,
) {
    Scaffold { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(24.dp),
            verticalArrangement = Arrangement.Center,
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            when (val deletion = session.accountDeletion) {
                AccountDeletion.Idle, AccountDeletion.Deleting -> LoadingMessage("Deleting your account…")
                is AccountDeletion.Failed -> Retry(
                    title = "Couldn't Finish Deleting",
                    message = deletion.message,
                    button = "Try Again",
                    session, onDelete, onCancel, onSignOut,
                )
                AccountDeletion.Unfinished -> Retry(
                    title = "Finish Deleting Your Account",
                    message = "Your profile has been deleted, but some of your account may be left.",
                    button = "Finish Deleting",
                    session, onDelete, onCancel, onSignOut,
                )
            }
        }
    }
}

@Composable
private fun Retry(
    title: String,
    message: String,
    button: String,
    session: SessionState,
    onDelete: () -> Unit,
    onCancel: () -> Unit,
    onSignOut: () -> Unit,
) {
    Icon(
        Icons.Outlined.WarningAmber,
        contentDescription = null,
        tint = MaterialTheme.colorScheme.error,
        modifier = Modifier.size(48.dp),
    )
    CenteredMessage(title, message) {
        Button(
            onClick = onDelete,
            enabled = !session.isSigningOut,
            colors = ButtonDefaults.buttonColors(
                containerColor = MaterialTheme.colorScheme.error,
                contentColor = MaterialTheme.colorScheme.onError,
            ),
            modifier = Modifier.padding(top = 24.dp, bottom = 8.dp),
        ) { Text(button) }
        if (session.canCancelAccountDeletion) {
            TextButton(onClick = onCancel, enabled = !session.isSigningOut) { Text("Not Now") }
        }
        TextButton(onClick = onSignOut, enabled = !session.isSigningOut) {
            Text(if (session.isSigningOut) "Signing out…" else "Sign out")
        }
    }
}
