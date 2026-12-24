package com.ktw.circumvent.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.HelpOutline
import androidx.compose.material.icons.outlined.Apps
import androidx.compose.material.icons.outlined.MailOutline
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import com.ktw.circumvent.BuildConfig
import com.ktw.circumvent.data.AppFeedback
import com.ktw.circumvent.ui.theme.LightColors
import com.ktw.circumvent.util.AppInvitation
import com.ktw.circumvent.util.AppLinks
import com.ktw.circumvent.util.OtherApps
import com.ktw.kraigkit.feedback.FeedbackFormStatus
import com.ktw.kraigkit.feedback.FeedbackFormStyle
import com.ktw.kraigkit.feedback.FeedbackFormView
import com.ktw.kraigkit.moreapps.AndroidMoreAppsSystem
import com.ktw.kraigkit.moreapps.MoreApp
import com.ktw.kraigkit.moreapps.MoreAppsStyle
import com.ktw.kraigkit.moreapps.MoreAppsView
import com.ktw.kraigkit.share.ShareCards
import com.ktw.kraigkit.share.ShareSheet

// Settings rows that use KraigKit, the code shared by Kraig's apps.

@Composable
fun ShareAppRow() {
    val activity = LocalActivity.current
    SettingsRow("Share Yak Yak", Icons.Outlined.Share) {
        if (activity != null && !ShareSheet.present(activity, AppInvitation.sharePlan, ShareCards(), tag = "app")) {
            Toast.makeText(activity, "No app found to share with.", Toast.LENGTH_LONG).show()
        }
    }
}

/** Not there at all while there is nothing to list. */
@Composable
fun MoreAppsRow() {
    val context = LocalContext.current
    val apps = remember(context) {
        OtherApps.listed(context.packageName, isInstalled = AndroidMoreAppsSystem(context)::isInstalled)
    }
    if (apps.isEmpty()) return
    var isOpen by rememberSaveable { mutableStateOf(false) }
    SettingsRow("More Apps", Icons.Outlined.Apps, subtitle = "Other apps from KTW APPS LLC") { isOpen = true }
    if (isOpen) MoreAppsSheet(apps, onDismiss = { isOpen = false })
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MoreAppsSheet(apps: List<MoreApp>, onDismiss: () -> Unit) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
    ) {
        Text(
            "More Apps",
            style = MaterialTheme.typography.titleLarge,
            modifier = Modifier.padding(horizontal = 24.dp).semantics { heading() },
        )
        MoreAppsView(
            apps = apps,
            campaignToken = OtherApps.config.campaignToken,
            allowsAppStoreFallback = OtherApps.config.allowsAppStoreFallback,
            style = MoreAppsStyle(
                // The kit writes in white on this, which the dark theme's orange is too light for.
                tint = LightColors.primary,
                foreground = MaterialTheme.colorScheme.onSurface,
                secondary = MaterialTheme.colorScheme.onSurfaceVariant,
                rowBackground = MaterialTheme.colorScheme.surfaceContainerHighest,
            ),
        )
    }
}

@Composable
fun SupportRow() {
    val context = LocalContext.current
    SettingsRow("Support", Icons.AutoMirrored.Outlined.HelpOutline) { openSupport(context) }
}

/** Starts an email to support. Without an email app, opens the support page. */
private fun openSupport(context: Context) {
    val mail = AppLinks.supportMailUrl(BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE)
    try {
        context.startActivity(Intent(Intent.ACTION_SENDTO, mail.toUri()))
    } catch (_: ActivityNotFoundException) {
        openWebLink(context, AppLinks.SUPPORT_PAGE_URL)
    }
}

@Composable
fun SendFeedbackRow() {
    var isOpen by rememberSaveable { mutableStateOf(false) }
    SettingsRow("Send Feedback", Icons.Outlined.MailOutline) { isOpen = true }
    if (isOpen) FeedbackSheet(onDismiss = { isOpen = false })
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FeedbackSheet(onDismiss: () -> Unit) {
    val context = LocalContext.current
    // A new one each time: one that has sent would show its confirmation again and close.
    val sender = remember { AppFeedback.sender(context) }
    // Closing the form while it sends would keep a message that did go out, to be sent twice.
    val canClose = { sender.status != FeedbackFormStatus.Sending }
    ModalBottomSheet(
        onDismissRequest = { if (canClose()) onDismiss() },
        sheetState = rememberModalBottomSheetState(
            skipPartiallyExpanded = true,
            confirmValueChange = { it != SheetValue.Hidden || canClose() },
        ),
    ) {
        FeedbackFormView(
            sender = sender,
            title = "Send Feedback",
            messagePrompt = "Found a bug or have an idea? Tell us. Your device model, Android and app version are " +
                "included, plus recent app logs while Crash Reports is on. Please don't include personal information.",
            sendTitle = "Send",
            statusText = AppFeedback::statusText,
            onDismiss = onDismiss,
            style = FeedbackFormStyle(
                tint = MaterialTheme.colorScheme.primary,
                background = BottomSheetDefaults.ContainerColor,
                foreground = MaterialTheme.colorScheme.onSurface,
                secondary = MaterialTheme.colorScheme.onSurfaceVariant,
                messageBackground = MaterialTheme.colorScheme.surfaceContainerHighest,
                messageBorderColor = MaterialTheme.colorScheme.outline,
            ),
        )
    }
}
