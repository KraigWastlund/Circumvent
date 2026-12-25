package com.ktw.circumvent.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Badge
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.util.ReadReceiptLogic

/** An open chat's Back button, with how many other chats have unread messages on its arrow. */
@Composable
fun UnreadBackButton(otherUnread: Int, onClick: () -> Unit) {
    Box {
        IconButton(onClick = onClick) {
            Icon(
                Icons.AutoMirrored.Filled.ArrowBack,
                contentDescription = ReadReceiptLogic.backButtonLabel(otherUnread),
            )
        }
        if (otherUnread > 0) {
            // Beside the button, not in it: the button's round shape would cut the number off.
            // Taps on it still reach the button, and a wide number moves the title over.
            Badge(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(start = 27.dp, top = 4.dp)
                    // The button already says it.
                    .clearAndSetSemantics {},
                containerColor = MaterialTheme.colorScheme.primary,
                contentColor = MaterialTheme.colorScheme.onPrimary,
            ) {
                Text(otherUnread.toString())
            }
        }
    }
}
