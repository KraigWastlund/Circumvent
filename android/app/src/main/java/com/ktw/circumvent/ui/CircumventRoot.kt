package com.ktw.circumvent.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument

@Composable
fun CircumventRoot(
    appViewModel: AppViewModel = viewModel(factory = AppViewModel.Factory),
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
        else -> SignedInNav(appViewModel)
    }
}

@Composable
private fun SignedInNav(appViewModel: AppViewModel) {
    val navController = rememberNavController()
    val session by appViewModel.state.collectAsStateWithLifecycle()

    NavHost(navController = navController, startDestination = "chats") {
        composable("chats") {
            ChatListScreen(
                session = session,
                titleFor = appViewModel::titleFor,
                onOpenChat = { chatId -> navController.navigate("thread/$chatId") },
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
            SettingsScreen(
                session = session,
                onSave = appViewModel::saveProfile,
                onSignOut = appViewModel::signOut,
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
