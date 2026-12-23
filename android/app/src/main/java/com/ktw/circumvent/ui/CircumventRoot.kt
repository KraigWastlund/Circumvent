package com.ktw.circumvent.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.ktw.circumvent.util.AccountDeletion

@Composable
fun CircumventRoot(
    appViewModel: AppViewModel = viewModel(factory = AppViewModel.Factory),
    onRequestNotificationPermission: () -> Unit = {},
) {
    val session by appViewModel.state.collectAsStateWithLifecycle()

    LifecycleEventEffect(Lifecycle.Event.ON_START) { appViewModel.onForeground() }

    when {
        !session.isSignedIn -> AuthGateScreen()
        session.accountDeletion != AccountDeletion.Idle -> {
            val context = LocalContext.current
            AccountDeletionScreen(
                session = session,
                onDelete = appViewModel::deleteAccount,
                onCancel = appViewModel::cancelAccountDeletion,
                onSignOut = { appViewModel.signOut(context) },
            )
        }
        !session.profileLoaded -> {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                val error = session.profileError
                if (error != null) {
                    LoadFailedMessage(
                        title = "Couldn't load your profile",
                        detail = "The app will keep retrying on its own.\n\n$error",
                        onRetry = appViewModel::retryProfile,
                    )
                } else {
                    LoadingMessage("Loading…")
                }
            }
        }
        session.needsProfileSetup -> ProfileSetupScreen(appViewModel)
        else -> {
            androidx.compose.runtime.LaunchedEffect(session.uid, session.profile?.uid) {
                if (session.profile != null) onRequestNotificationPermission()
            }
            SignedInNav(appViewModel)
            session.notice?.let { notice ->
                AlertDialog(
                    onDismissRequest = appViewModel::dismissNotice,
                    text = { Text(notice) },
                    confirmButton = { TextButton(onClick = appViewModel::dismissNotice) { Text("OK") } },
                )
            }
        }
    }
}

@Composable
private fun SignedInNav(appViewModel: AppViewModel) {
    val navController = rememberNavController()
    val session by appViewModel.state.collectAsStateWithLifecycle()

    androidx.compose.runtime.LaunchedEffect(session.pendingChatId) {
        val chatId = session.pendingChatId ?: return@LaunchedEffect
        navController.navigate("thread/$chatId") {
            launchSingleTop = true
        }
        appViewModel.consumePendingChatId()
    }

    NavHost(navController = navController, startDestination = "chats") {
        composable("chats") {
            ChatListScreen(
                session = session,
                titleFor = appViewModel::titleFor,
                onOpenChat = { chatId -> navController.navigate("thread/$chatId") },
                onAnswerInvite = { invite, accept ->
                    appViewModel.answerInvite(invite, accept) { chatId -> navController.navigate("thread/$chatId") }
                },
                onNewChat = { navController.navigate("new") },
                onSettings = {
                    // An earlier photo problem.
                    appViewModel.clearError()
                    navController.navigate("settings")
                },
                onRefresh = appViewModel::refreshChats,
            )
        }
        composable("new") {
            val uid = session.uid.orEmpty()
            val phone = session.phoneNumber.orEmpty()
            NewChatScreen(
                uid = uid,
                phone = phone,
                displayName = session.profile?.displayName,
                onBack = { navController.popBackStack() },
                onCreated = { chatId ->
                    navController.popBackStack()
                    navController.navigate("thread/$chatId")
                },
            )
        }
        composable("settings") {
            val context = LocalContext.current
            SettingsScreen(
                session = session,
                onSaveChanges = appViewModel::saveProfileAfterClose,
                onPhotoPicked = appViewModel::updateProfilePhoto,
                onPhotoRemoved = appViewModel::removeProfilePhoto,
                onPhotoError = appViewModel::showError,
                onSignOut = { appViewModel.signOut(context) },
                onDeleteAccount = appViewModel::deleteAccount,
                onBlockedPeople = { navController.navigate("blockedPeople") { launchSingleTop = true } },
                onWhatsNew = { navController.navigate("whatsNew") { launchSingleTop = true } },
                onBack = { navController.popBackStack() },
            )
        }
        composable("blockedPeople") {
            BlockedPeopleScreen(
                session = session,
                onUnblock = { uid -> appViewModel.setBlocked(uid, blocked = false) },
                onBack = { navController.popBackStack() },
            )
        }
        composable("whatsNew") {
            WhatsNewScreen(onBack = { navController.popBackStack() })
        }
        composable(
            route = "thread/{chatId}",
            arguments = listOf(navArgument("chatId") { type = NavType.StringType }),
        ) { entry ->
            val chatId = entry.arguments?.getString("chatId").orEmpty()
            ChatThreadScreen(
                chatId = chatId,
                session = session,
                titleFor = appViewModel::titleFor,
                onShowPeople = appViewModel::followProfiles,
                onLeft = {
                    appViewModel.removeLeftChat(chatId)
                    navController.popBackStack("chats", inclusive = false)
                },
                onSetBlocked = appViewModel::setBlocked,
                onError = appViewModel::showNotice,
                onBack = { navController.popBackStack() },
            )
        }
    }
}
