package com.ktw.circumvent.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.width
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavController
import com.ktw.circumvent.util.ChatSplitLayout

internal const val CHATS_ROUTE = "chats"
internal const val THREAD_ROUTE = "thread/{chatId}"

/** The chat this screen shows, if it is a chat. */
internal val NavBackStackEntry.threadChatId: String?
    get() = if (destination.route == THREAD_ROUTE) arguments?.getString("chatId") else null

/**
 * Shows a chat. One that is already open, perhaps behind Settings, comes back with its draft.
 *
 * @param replacesOpen Closes what is open beside the list; otherwise Back returns to it.
 */
internal fun NavController.openChat(chatId: String, replacesOpen: Boolean) {
    if (currentBackStackEntry?.threadChatId == chatId) return
    if (popBackStack("thread/$chatId", inclusive = false)) return
    navigate("thread/$chatId") {
        if (replacesOpen) popUpTo(CHATS_ROUTE)
    }
}

/** Shows Settings or New chat, once: beside the list, their buttons stay within reach. */
internal fun NavController.openFromList(route: String) {
    if (popBackStack(route, inclusive = false)) return
    navigate(route) { launchSingleTop = true }
}

/** The app window's size. */
@Composable
internal fun windowSize(): DpSize {
    val pixels = LocalWindowInfo.current.containerSize
    return with(LocalDensity.current) { DpSize(pixels.width.toDp(), pixels.height.toDp()) }
}

/** What covers both panes, if anything. Null when there is only one. */
private val LocalPanesCover = staticCompositionLocalOf<MutableState<(@Composable () -> Unit)?>?> { null }

/** [detail] on its own, or with [list] on its left when [sideBySide]. */
@Composable
internal fun ChatPanes(sideBySide: Boolean, list: @Composable () -> Unit, detail: @Composable () -> Unit) {
    val cover = remember { mutableStateOf<(@Composable () -> Unit)?>(null) }
    Box(Modifier.fillMaxSize()) {
        // TalkBack shouldn't reach what is covered.
        Row(if (cover.value != null) Modifier.clearAndSetSemantics {} else Modifier) {
            if (sideBySide) {
                Box(
                    Modifier
                        .width(ChatSplitLayout.listWidth(windowSize().width.value).dp)
                        .fillMaxHeight()
                        // Only the pane at an edge of the screen keeps clear of the bars there.
                        .consumeWindowInsets(WindowInsets.safeDrawing.only(WindowInsetsSides.End)),
                ) { list() }
                VerticalDivider()
            }
            Box(
                Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    .then(
                        if (sideBySide) {
                            Modifier.consumeWindowInsets(WindowInsets.safeDrawing.only(WindowInsetsSides.Start))
                        } else {
                            Modifier
                        },
                    ),
            ) {
                CompositionLocalProvider(LocalPanesCover provides cover.takeIf { sideBySide }, content = detail)
            }
        }
        cover.value?.invoke()
    }
}

/** Shows [content] over the list as well when that is beside the chat. */
@Composable
internal fun CoveringBothPanes(content: @Composable () -> Unit) {
    val cover = LocalPanesCover.current
    if (cover == null) {
        content()
        return
    }
    val current by rememberUpdatedState(content)
    DisposableEffect(cover) {
        val shown: @Composable () -> Unit = { current() }
        cover.value = shown
        onDispose { if (cover.value === shown) cover.value = null }
    }
}

/** Beside the list while no chat is open. */
@Composable
internal fun NoChatSelected() {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        CenteredMessage("No chat selected", "Choose a chat from the list.")
    }
}
