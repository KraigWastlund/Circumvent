package com.ktw.circumvent.ui

import androidx.compose.runtime.Composable

@Composable
fun CircumventRoot(
    signedInUid: String?,
    onSignOut: () -> Unit,
) {
    if (signedInUid.isNullOrBlank()) {
        AuthGateScreen()
    } else {
        ChatListScreen(onSignOut = onSignOut)
    }
}
