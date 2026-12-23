package com.ktw.circumvent.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.ktw.circumvent.push.PushNotifications

@Composable
fun CircumventRoot(
    appViewModel: AppViewModel = viewModel(factory = AppViewModel.Factory),
    onRequestNotificationPermission: () -> Unit = {},
) {
    val session by appViewModel.state.collectAsStateWithLifecycle()

    when {
        !session.isSignedIn -> AuthGateScreen()
        !session.profileLoaded -> {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator()
            }
        }
        session.needsProfileSetup -> ProfileSetupScreen(appViewModel)
        else -> {
            androidx.compose.runtime.LaunchedEffect(session.uid, session.profile?.uid) {
                if (session.profile != null) onRequestNotificationPermission()
            }
            SignedInNav(appViewModel)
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

    // Also on return to the app: a chat may have been read on another device meanwhile.
    val context = LocalContext.current
    LifecycleResumeEffect(session.uid, session.chats) {
        PushNotifications.clearStale(context, session.chats, session.uid.orEmpty())
        onPauseOrDispose {}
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
                onSettings = { navController.navigate("settings") },
            )
        }
        composable("new") {
            val uid = session.uid.orEmpty()
            val phone = session.phoneNumber.orEmpty()
            NewChatScreen(
                uid = uid,
                phone = phone,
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
                onSave = appViewModel::saveProfile,
                onSignOut = { appViewModel.signOut(context) },
                onBack = { navController.popBackStack() },
            )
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
                onBack = { navController.popBackStack() },
            )
        }
    }
}
