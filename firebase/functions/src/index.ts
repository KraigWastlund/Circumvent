import {initializeApp} from "firebase-admin/app";
import {FieldValue, getFirestore} from "firebase-admin/firestore";
import {getMessaging} from "firebase-admin/messaging";
import {logger} from "firebase-functions";
import {onDocumentCreated, onDocumentUpdatedWithAuthContext} from "firebase-functions/firestore";
import {onCall} from "firebase-functions/https";
import {
  handleAddGroupMemberByUid,
  handleCreateGroup,
  handleInviteToGroup,
  handleRespondToGroupInvite,
  type GroupDeps,
} from "./groupInvites";
import {
  applyRateLimit,
  handleSearchUsersByName,
  type ProfileRecord,
} from "./members";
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
import {
  isSystemMessageType,
  MEMBER_ADDED_TYPE,
  memberAddedMessageId,
  memberAddedText,
  memberAddition,
  memberLabel,
  recordedActor,
  SYSTEM_SENDER_ID,
} from "./systemMessages";

initializeApp();

/**
 * Server-only: who invited a member who joined through respondToGroupInvite. No rule matches this
 * collection, so the catch-all deny keeps clients out.
 */
function memberAdderRef(chatId: string, addedUid: string) {
  return getFirestore().collection("memberAdders").doc(`${chatId}_${addedUid}`);
}

/** gRPC status of creating a document that already exists. */
const ALREADY_EXISTS = 6;

async function displayNameFor(uid: string): Promise<string> {
  if (!uid) {
    return "";
  }
  const db = getFirestore();
  const publicSnap = await db.collection("publicProfiles").doc(uid).get();
  const publicName = publicSnap.get("displayName");
  if (typeof publicName === "string" && publicName.trim().length > 0) {
    return publicName.trim();
  }
  const userSnap = await db.collection("users").doc(uid).get();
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
    if (isSystemMessageType(message.type)) {
      // Thread lines like "Kraig added Logan" are quiet: no push.
      return;
    }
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
    const senderName = await displayNameFor(senderId);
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

/**
 * Posts "Kraig added Logan" in the thread when a group gains a member, whichever app or
 * version added them. Written here rather than by the app so it can't be forged: the rules
 * reject this message type from clients, and the adder comes from Firestore's own record of
 * who made the write, or from respondToGroupInvite's record of who invited them.
 *
 * Runs on every chat update (typing and read markers too), so it returns early without
 * reading anything unless memberIds grew. It never writes the chat document: the list
 * preview, unread state and badge stay about real messages.
 */
export const onChatMemberAdded = onDocumentUpdatedWithAuthContext(
  "chats/{chatId}",
  async (event) => {
    const after = event.data?.after;
    const chat = after?.data();
    const before = event.data?.before.data();
    let addition = memberAddition(before, chat, event.authId);
    if (!after || !chat || !addition) {
      return;
    }

    const {chatId} = event.params;
    if (!addition.actorId) {
      const record = await memberAdderRef(chatId, addition.addedIds[0]).get();
      addition = memberAddition(before, chat, recordedActor(record.data(), chat.updatedAt)) ?? addition;
    }
    const {addedIds, actorId} = addition;
    if (!actorId) {
      logger.warn("onChatMemberAdded: writer is not a known member, leaving the adder out", {
        chatId,
        authType: event.authType,
        hasAuthId: Boolean(event.authId),
      });
    }

    const label = async (uid: string) => memberLabel(await displayNameFor(uid));
    const [actorLabel, addedLabels] = await Promise.all([
      actorId ? label(actorId) : null,
      Promise.all(addedIds.map(label)),
    ]);

    const messageRef = after.ref.collection("messages").doc(memberAddedMessageId(event.id));
    try {
      await messageRef.create({
        senderId: SYSTEM_SENDER_ID,
        type: MEMBER_ADDED_TYPE,
        text: memberAddedText(actorLabel, addedLabels),
        addedIds,
        ...(actorId ? {actorId} : {}),
        // When the member was added, not when this ran, so a slow start can't put the
        // line after messages sent since.
        createdAt: after.updateTime ?? FieldValue.serverTimestamp(),
      });
    } catch (error) {
      if ((error as {code?: unknown}).code === ALREADY_EXISTS) {
        return; // Redelivered event.
      }
      throw error;
    }
    logger.info("onChatMemberAdded: posted", {chatId, messageId: messageRef.id, addedCount: addedIds.length});
  },
);

/**
 * Server-only per-uid search counters. No rule matches this collection, so the
 * catch-all deny keeps clients from reading or resetting it.
 */
const SEARCH_RATE_LIMIT_COLLECTION = "searchRateLimits";
/** Same, for creating groups and sending invites. */
const INVITE_RATE_LIMIT_COLLECTION = "inviteRateLimits";

async function consumeQuota(collection: string, uid: string): Promise<boolean> {
  const db = getFirestore();
  const ref = db.collection(collection).doc(uid);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const decision = applyRateLimit(snap.data(), Date.now());
    if (decision.allowed) {
      tx.set(ref, {
        windowStartMs: decision.next.windowStartMs,
        count: decision.next.count,
        updatedAt: FieldValue.serverTimestamp(),
      });
    }
    return decision.allowed;
  });
}

async function listDirectoryProfiles(): Promise<ProfileRecord[]> {
  // Only the public card fields are read; the result is filtered and trimmed
  // to {uid, displayName, avatarColor, photoURL} in members.ts.
  const snap = await getFirestore()
    .collection("publicProfiles")
    .select("displayName", "avatarColor", "photoURL")
    .get();
  return snap.docs.map((doc) => ({id: doc.id, data: doc.data()}));
}

/**
 * Case-insensitive display-name prefix search over publicProfiles for the
 * Add member screen. Signed-in only, rate limited per uid, at most 10 results,
 * never returns phone numbers.
 */
export const searchUsersByName = onCall(async (request) => {
  const response = await handleSearchUsersByName(request, {
    consumeSearchQuota: (uid) => consumeQuota(SEARCH_RATE_LIMIT_COLLECTION, uid),
    listProfiles: listDirectoryProfiles,
  });
  logger.info("searchUsersByName", {
    uid: request.auth?.uid,
    resultCount: response.results.length,
  });
  return response;
});

const groupDeps: GroupDeps = {
  consumeInviteQuota: (uid) => consumeQuota(INVITE_RATE_LIMIT_COLLECTION, uid),
  runTransaction: (fn) => {
    const db = getFirestore();
    const chatRef = (chatId: string) => db.collection("chats").doc(chatId);
    const inviteRef = (chatId: string, uid: string) => chatRef(chatId).collection("invites").doc(uid);
    return db.runTransaction((tx) => fn({
      getChat: async (chatId) => (await tx.get(chatRef(chatId))).data(),
      getUser: async (uid) => (await tx.get(db.collection("users").doc(uid))).data(),
      getInvite: async (chatId, uid) => (await tx.get(inviteRef(chatId, uid))).data(),
      listInvitedUids: async (chatId) => (
        (await tx.get(chatRef(chatId).collection("invites"))).docs.map((doc) => doc.id)
      ),
      createGroup: (creatorUid, title) => {
        const ref = db.collection("chats").doc();
        tx.create(ref, {
          memberIds: [creatorUid],
          isGroup: true,
          title,
          createdBy: creatorUid,
          createdAt: FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
        });
        return ref.id;
      },
      createInvite: (invite) => {
        tx.create(inviteRef(invite.chatId, invite.uid), {...invite, createdAt: FieldValue.serverTimestamp()});
      },
      deleteInvite: (chatId, uid) => {
        tx.delete(inviteRef(chatId, uid));
      },
      updateMembers: (chatId, memberIds) => {
        tx.update(chatRef(chatId), {memberIds, updatedAt: FieldValue.serverTimestamp()});
      },
      recordAdder: (chatId, addedUid, actorId) => {
        // Same commit time as the chat's updatedAt above; see recordedActor.
        tx.set(memberAdderRef(chatId, addedUid), {actorId, addedAt: FieldValue.serverTimestamp()});
      },
    }));
  },
};

/** Creates a group with the caller as its only member and invites everyone else. */
export const createGroup = onCall(async (request) => {
  const response = await handleCreateGroup(request, groupDeps);
  logger.info("createGroup", {
    uid: request.auth?.uid,
    chatId: response.chatId,
    invitedCount: response.invited.length,
  });
  return response;
});

/** Invites people to a group the caller belongs to. They join only if they accept. */
export const inviteToGroup = onCall(async (request) => {
  const response = await handleInviteToGroup(request, groupDeps);
  logger.info("inviteToGroup", {uid: request.auth?.uid, invitedCount: response.invited.length});
  return response;
});

/** Joins the group or declines, for the invited person themselves. */
export const respondToGroupInvite = onCall(async (request) => {
  const response = await handleRespondToGroupInvite(request, groupDeps);
  logger.info("respondToGroupInvite", {uid: request.auth?.uid, joined: response.joined});
  return response;
});

/** For app builds up to 15: sends an invite, as inviteToGroup does. */
export const addGroupMemberByUid = onCall(async (request) => {
  const response = await handleAddGroupMemberByUid(request, groupDeps);
  logger.info("addGroupMemberByUid: invited", {uid: request.auth?.uid, invited: response.uid});
  return response;
});
