package com.ktw.circumvent.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.ktw.circumvent.push.PushNotifications
import com.ktw.circumvent.util.AccountDeletion
import com.ktw.circumvent.util.ChatSplitLayout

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

    val sideBySide = windowSize().let { ChatSplitLayout.isSideBySide(it.width.value, it.height.value) }
    val openChat = { chatId: String ->
        navController.openChat(chatId, replacesOpen = sideBySide)
        appViewModel.unhideOpenedChat(chatId)
    }

    androidx.compose.runtime.LaunchedEffect(session.pendingChatId) {
        val chatId = session.pendingChatId ?: return@LaunchedEffect
        openChat(chatId)
        appViewModel.consumePendingChatId()
    }

    // Also on return to the app: a chat may have been read on another device meanwhile.
    // Not on every change to a chat, such as someone typing.
    val appContext = LocalContext.current
    val myUid = session.uid.orEmpty()
    val notificationState = remember(session.chats, myUid) {
        session.chats.map { listOf(it.id, it.lastReadAtEpochMs[myUid], it.hiddenAtEpochMs[myUid], it.isMutedBy(myUid)) }
    }
    LifecycleResumeEffect(myUid, notificationState) {
        PushNotifications.clearStale(appContext, session.chats, myUid)
        onPauseOrDispose {}
    }

    val chatList = @Composable {
        val current by navController.currentBackStackEntryAsState()
        ChatListScreen(
            session = session,
            titleFor = appViewModel::titleFor,
            onOpenChat = openChat,
            onAnswerInvite = { invite, accept -> appViewModel.answerInvite(invite, accept, openChat) },
            onNewChat = { navController.openFromList("new") },
            onSettings = {
                // An earlier photo problem.
                appViewModel.clearError()
                navController.openFromList("settings")
            },
            onRefresh = appViewModel::refreshChats,
            onBookmarks = { navController.openFromList("bookmarks") },
            onSetUnread = appViewModel::setUnread,
            onSetPinned = appViewModel::setPinned,
            onReorderPins = appViewModel::reorderPins,
            onFollowUnread = appViewModel::followUnread,
            onDelete = { chatId ->
                // Beside the list the chat may be open; it closes, as it would be in no list.
                if (current?.threadChatId == chatId) navController.popBackStack()
                appViewModel.hideChat(chatId)
            },
            onUndoDelete = appViewModel::unhideChat,
            openChatId = if (sideBySide) current?.threadChatId else null,
        )
    }

    // The same screens are open in both layouts, so turning a tablet keeps the chat and its draft
    // even if only one of the two orientations has room for the list.
    ChatPanes(sideBySide, list = chatList) {
    NavHost(navController = navController, startDestination = CHATS_ROUTE) {
        composable(CHATS_ROUTE) {
            if (sideBySide) NoChatSelected() else chatList()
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
                    openChat(chatId)
                },
            )
        }
        composable("bookmarks") {
            BookmarksScreen(
                session = session,
                titleFor = appViewModel::titleFor,
                messageFor = appViewModel::bookmarkedMessage,
                onOpen = { bookmark ->
                    appViewModel.startOpeningBookmark(bookmark)
                    openChat(bookmark.chatId)
                },
                onRemove = appViewModel::removeBookmark,
                onShowPeople = appViewModel::followProfiles,
                onRetry = appViewModel::retryBookmarks,
                onBack = { navController.popBackStack() },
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
                onPinnedColumns = appViewModel::setPinnedColumns,
                onMyBirthday = { navController.navigate("myBirthday") { launchSingleTop = true } },
                onBlockedPeople = { navController.navigate("blockedPeople") { launchSingleTop = true } },
                onWhatsNew = { navController.navigate("whatsNew") { launchSingleTop = true } },
                onBack = { navController.popBackStack() },
            )
        }
        composable("myBirthday") {
            val birthdays = remember(myUid) { appViewModel.myBirthdays(myUid) }
            MyBirthdayScreen(
                session = session,
                birthdays = birthdays,
                titleFor = appViewModel::titleFor,
                onSave = appViewModel::saveBirthday,
                onDelete = appViewModel::deleteBirthday,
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
            route = THREAD_ROUTE,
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
                    navController.popBackStack(CHATS_ROUTE, inclusive = false)
                },
                onSetBlocked = appViewModel::setBlocked,
                onError = appViewModel::showNotice,
                bookmarking = ThreadBookmarks(
                    ids = session.bookmarkedIds,
                    onAdd = appViewModel::addBookmark,
                    onRemove = appViewModel::removeBookmark,
                    opening = session.openingBookmark?.takeIf { it.chatId == chatId },
                    onOpened = appViewModel::finishOpeningBookmark,
                ),
                onBack = if (sideBySide) null else ({ navController.popBackStack() }),
            )
        }
    }
    }
}
