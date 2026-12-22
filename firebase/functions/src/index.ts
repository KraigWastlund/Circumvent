import {initializeApp} from "firebase-admin/app";
import {FieldValue, getFirestore} from "firebase-admin/firestore";
import {getMessaging} from "firebase-admin/messaging";
import {logger} from "firebase-functions";
import {onDocumentCreated} from "firebase-functions/firestore";
import {
  buildMulticastPayload,
  groupTokensByUid,
  notificationCopy,
  staleTokensFromResponses,
  tokenEntries,
  uniqueTokens,
  unmutedRecipientIds,
  type ChatMessagePayload,
  type ChatPayload,
  type DeviceToken,
} from "./push";

initializeApp();

async function senderDisplayName(senderId: string): Promise<string> {
  if (!senderId) {
    return "";
  }
  const db = getFirestore();
  const publicSnap = await db.collection("publicProfiles").doc(senderId).get();
  const publicName = publicSnap.get("displayName");
  if (typeof publicName === "string" && publicName.trim().length > 0) {
    return publicName.trim();
  }
  const userSnap = await db.collection("users").doc(senderId).get();
  const userName = userSnap.get("displayName");
  return typeof userName === "string" ? userName.trim() : "";
}

async function pruneStaleTokens(stale: DeviceToken[]): Promise<void> {
  if (stale.length === 0) {
    return;
  }
  const db = getFirestore();
  const grouped = groupTokensByUid(stale);
  await Promise.all(Object.entries(grouped).map(async ([uid, tokens]) => {
    const updates: Record<string, unknown> = {
      updatedAt: FieldValue.serverTimestamp(),
    };
    for (const entry of tokens) {
      updates[`fcmTokens.${entry.deviceId}`] = FieldValue.delete();
    }
    try {
      await db.collection("users").doc(uid).update(updates);
    } catch (error) {
      logger.warn("onMessageCreated: failed to prune FCM tokens", {
        uid,
        error: error instanceof Error ? error.message : String(error),
      });
    }
  }));
}

/**
 * Production FCM fan-out for new chat messages.
 * Loads chat members and the sender display name, skips the sender and muted
 * recipients, multicasts to registered device tokens, and prunes stale tokens.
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
    const recipients = unmutedRecipientIds(chat.memberIds, senderId, chat.mutedBy);
    if (recipients.length === 0) {
      logger.info("onMessageCreated: no recipients", {chatId, messageId, senderId});
      return;
    }

    const userSnaps = await getFirestore().getAll(
      ...recipients.map((uid) => getFirestore().collection("users").doc(uid)),
    );

    const devices = uniqueTokens(userSnaps.flatMap((userSnap) => (
      tokenEntries(userSnap.id, userSnap.get("fcmTokens"))
    )));
    const senderName = await senderDisplayName(senderId);
    const copy = notificationCopy(chat, message, senderName);

    logger.info("onMessageCreated: prepared FCM notification", {
      chatId,
      messageId,
      senderId,
      recipientCount: recipients.length,
      tokenCount: devices.length,
    });

    if (devices.length === 0) {
      return;
    }

    const payload = buildMulticastPayload({
      tokens: devices.map((device) => device.token),
      title: copy.title,
      body: copy.body,
      chatId,
      messageId,
      type: message.type,
    });

    const response = await getMessaging().sendEachForMulticast(payload);
    const stale = staleTokensFromResponses(devices, response.responses);
    await pruneStaleTokens(stale);

    logger.info("onMessageCreated: FCM send complete", {
      chatId,
      messageId,
      successCount: response.successCount,
      failureCount: response.failureCount,
      prunedTokenCount: stale.length,
    });
  },
);
