import {initializeApp} from "firebase-admin/app";
import {getFirestore} from "firebase-admin/firestore";
import {getMessaging} from "firebase-admin/messaging";
import {logger} from "firebase-functions";
import {onDocumentCreated} from "firebase-functions/firestore";
import {
  notificationBody,
  notificationTitle,
  recipientIds,
  stringList,
  type ChatMessagePayload,
  type ChatPayload,
} from "./push";

initializeApp();

/**
 * Starter FCM fan-out for new chat messages.
 * M0 logs the intended recipients and sends a multicast notification when
 * member devices have registered fcmTokens on users/{uid}.
 */
export const onMessageCreated = onDocumentCreated(
  "chats/{chatId}/messages/{messageId}",
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) {
      logger.warn("onMessageCreated skipped: missing message snapshot", {
        chatId: event.params.chatId,
        messageId: event.params.messageId,
      });
      return;
    }

    const chatId = event.params.chatId;
    const messageId = event.params.messageId;
    const message = snapshot.data() as ChatMessagePayload;
    const senderId = typeof message.senderId === "string" ? message.senderId : "";

    const chatSnap = await getFirestore().collection("chats").doc(chatId).get();
    if (!chatSnap.exists) {
      logger.warn("onMessageCreated skipped: chat not found", {chatId, messageId});
      return;
    }

    const chat = chatSnap.data() as ChatPayload;
    const recipients = recipientIds(chat.memberIds, senderId);
    if (recipients.length === 0) {
      logger.info("onMessageCreated: no recipients", {chatId, messageId, senderId});
      return;
    }

    const userSnaps = await getFirestore().getAll(
      ...recipients.map((uid) => getFirestore().collection("users").doc(uid)),
    );

    const tokens = userSnaps.flatMap((userSnap) => stringList(userSnap.get("fcmTokens")));
    const title = notificationTitle(chat);
    const body = notificationBody(message);

    logger.info("onMessageCreated: prepared FCM notification", {
      chatId,
      messageId,
      senderId,
      recipientCount: recipients.length,
      tokenCount: tokens.length,
    });

    if (tokens.length === 0) {
      return;
    }

    const response = await getMessaging().sendEachForMulticast({
      tokens,
      notification: {title, body},
      data: {
        chatId,
        messageId,
        type: typeof message.type === "string" ? message.type : "text",
      },
    });

    logger.info("onMessageCreated: FCM send complete", {
      chatId,
      messageId,
      successCount: response.successCount,
      failureCount: response.failureCount,
    });
  },
);
