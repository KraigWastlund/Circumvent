package com.ktw.circumvent.push

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import com.ktw.circumvent.MainActivity
import com.ktw.circumvent.R
import com.ktw.circumvent.data.UserRepository
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.util.ChatNotificationTag
import com.ktw.circumvent.util.NotificationRouting
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import java.util.UUID

/** The chat on screen, or null while the app is in the background or the phone is locked. */
object ActiveChatTracker {
    @Volatile
    var viewingChatId: String? = null
}

object PushNotifications {
    const val CHANNEL_ID = "messages"
    /** Mentions in muted chats: they alert, but never put a dot or count on the app icon. */
    const val MUTED_CHANNEL_ID = "messages_muted"
    private const val PREFS = "circumvent.push"
    private const val DEVICE_ID_KEY = "deviceId"
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val users = UserRepository()

    fun deviceId(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val existing = prefs.getString(DEVICE_ID_KEY, null)
        if (!existing.isNullOrBlank()) return existing
        val created = "android-${UUID.randomUUID()}"
        prefs.edit().putString(DEVICE_ID_KEY, created).apply()
        return created
    }

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java)
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Messages",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "New chat messages"
            enableVibration(true)
        }
        manager.createNotificationChannel(channel)
        manager.createNotificationChannel(
            NotificationChannel(
                MUTED_CHANNEL_ID,
                "Mentions in muted chats",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "Messages that mention you in a chat you muted"
                enableVibration(true)
                setShowBadge(false)
            },
        )
    }

    fun needsRuntimePermission(): Boolean = Build.VERSION.SDK_INT >= 33

    fun hasPermission(context: Context): Boolean {
        if (!needsRuntimePermission()) return true
        return ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    }

    fun registerAfterSignIn(context: Context) {
        ensureChannel(context)
        refreshToken(context)
    }

    fun refreshToken(context: Context) {
        val uid = FirebaseAuth.getInstance().currentUser?.uid ?: return
        scope.launch {
            runCatching {
                val token = FirebaseMessaging.getInstance().token.await()
                users.saveFcmToken(uid, deviceId(context), token)
            }
        }
    }

    suspend fun removeTokenForSignOut(context: Context) {
        val uid = FirebaseAuth.getInstance().currentUser?.uid ?: return
        runCatching { users.removeFcmToken(uid, deviceId(context)) }
        deleteDeviceToken()
        NotificationManagerCompat.from(context).cancelAll()
    }

    /** Stops pushes to this phone. Enough by itself once the account, with the token stored in it, is gone. */
    suspend fun deleteDeviceToken() {
        runCatching { FirebaseMessaging.getInstance().deleteToken().await() }
    }

    /** The chat is on screen: takes away its notifications, except reminders, which it doesn't show. */
    fun clearChat(context: Context, chatId: String) = clear(context) { tag, _ -> tag.chatId == chatId }

    /** Takes away notifications of messages already read, and icon dots of muted chats. */
    fun clearStale(context: Context, chats: List<Chat>, uid: String) {
        val byId = chats.associateBy { it.id }
        clear(context) { tag, badged -> byId[tag.chatId]?.let { tag.isStale(it, uid, badged) } == true }
    }

    private fun clear(context: Context, matches: (ChatNotificationTag, badged: Boolean) -> Boolean) {
        val manager = context.getSystemService(NotificationManager::class.java)
        for (shown in manager.activeNotifications) {
            val tag = ChatNotificationTag.parse(shown.tag) ?: continue
            if (matches(tag, shown.notification.channelId != MUTED_CHANNEL_ID)) manager.cancel(shown.tag, shown.id)
        }
    }

    fun showMessageNotification(
        context: Context,
        title: String,
        body: String,
        chatId: String?,
        tag: String?,
        channelId: String?,
    ) {
        ensureChannel(context)
        if (!hasPermission(context)) return
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            if (!chatId.isNullOrBlank()) putExtra(NotificationRouting.EXTRA_CHAT_ID, chatId)
        }
        val pending = PendingIntent.getActivity(
            context,
            chatId?.hashCode() ?: 0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val channel = if (channelId == MUTED_CHANNEL_ID) MUTED_CHANNEL_ID else CHANNEL_ID
        val notification = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(body)
            // As when Android shows the push itself: a mention's group and words don't fit on one line.
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(pending)
            .build()
        NotificationManagerCompat.from(context).notify(tag, 0, notification)
    }
}

class CircumventMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        val uid = FirebaseAuth.getInstance().currentUser?.uid ?: return
        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            runCatching {
                UserRepository().saveFcmToken(uid, PushNotifications.deviceId(applicationContext), token)
            }
        }
    }

    override fun onMessageReceived(message: RemoteMessage) {
        val chatId = NotificationRouting.chatIdFromIntentExtras(
            message.data[NotificationRouting.EXTRA_CHAT_ID],
        )
        if (NotificationRouting.shouldSuppressForegroundBanner(ActiveChatTracker.viewingChatId, chatId)) {
            return
        }
        val title = NotificationRouting.title(message.notification?.title, message.data["title"])
        val body = message.notification?.body ?: message.data["body"] ?: "New message"
        // Reminders have no tag of their own. This one only keeps them from replacing each other.
        val tag = message.notification?.tag ?: message.messageId
        PushNotifications.showMessageNotification(
            applicationContext, title, body, chatId, tag, message.notification?.channelId,
        )
    }
}
