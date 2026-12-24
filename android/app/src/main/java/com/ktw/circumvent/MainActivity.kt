package com.ktw.circumvent

import android.Manifest
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import com.ktw.circumvent.data.AppearanceSetting
import com.ktw.circumvent.data.AvatarImages
import com.ktw.circumvent.data.FirebaseBootstrap
import com.ktw.circumvent.push.PushNotifications
import com.ktw.circumvent.ui.AppViewModel
import com.ktw.circumvent.ui.CircumventRoot
import com.ktw.circumvent.ui.theme.CircumventTheme
import com.ktw.circumvent.util.NotificationRouting

class MainActivity : ComponentActivity() {
    private val appViewModel: AppViewModel by viewModels { AppViewModel.Factory }

    private val notificationPermission = registerForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { /* The in-app chat still works if the user declines. */ }

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(newBase)
        AppearanceSetting(newBase).applyTo(this)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        FirebaseBootstrap.configure()
        AvatarImages.keepOnDisk(this)
        PushNotifications.ensureChannel(this)
        enableEdgeToEdge()
        // Turning the device starts over with the same intent. The chat it opened may be closed by now.
        if (savedInstanceState == null) consumeChatIntent(intent)
        setContent {
            CircumventTheme {
                CircumventRoot(
                    appViewModel = appViewModel,
                    onRequestNotificationPermission = ::requestNotificationPermissionIfNeeded,
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        consumeChatIntent(intent)
    }

    private fun consumeChatIntent(intent: Intent?) {
        val chatId = NotificationRouting.chatIdFromIntentExtras(
            intent?.getStringExtra(NotificationRouting.EXTRA_CHAT_ID),
            intent?.getStringExtra("chatId"),
        )
        if (!chatId.isNullOrBlank()) {
            appViewModel.openChatFromNotification(chatId)
        }
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= 33 && !PushNotifications.hasPermission(this)) {
            notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
        PushNotifications.registerAfterSignIn(this)
    }
}
