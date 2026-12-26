import {initializeApp} from "firebase-admin/app";
import {getAuth} from "firebase-admin/auth";
import {FieldPath, FieldValue, getFirestore, Timestamp, type DocumentReference} from "firebase-admin/firestore";
import {getMessaging} from "firebase-admin/messaging";
import {getStorage} from "firebase-admin/storage";
import {logger} from "firebase-functions";
import {
  onDocumentCreated,
  onDocumentUpdatedWithAuthContext,
  onDocumentWritten,
  onDocumentWrittenWithAuthContext,
} from "firebase-functions/firestore";
import {onCall} from "firebase-functions/https";
import {defineSecret} from "firebase-functions/params";
import {onSchedule} from "firebase-functions/scheduler";
import {
  deleteIdentity,
  deleteSignIn,
  handleDeleteMyAccount,
  leaveChats,
  leaveGames,
} from "./accountDeletion";
import {alertSoundFor} from "./alertSounds";
import {
  buildReminderMessages,
  eventOwner,
  nextReminder,
  parseEvent,
  reminderCopy,
} from "./events";
import {
  finishDueGame,
  GAME_KIND,
  GAME_TEXTS,
  gameSecretsId,
  handleGuessLinks,
  handleGuessWord,
  handleJoinGame,
  handleStartGame,
  handleSubmitGame,
  questionLists,
  type DailyGame,
  type LatestKind,
  type GameEnding,
} from "./games";
import {NEW_LIVE, QUICK_DRAW_KIND} from "./quickDraw";
import {handlePlayQuickDraw, type QuickDrawTransaction} from "./quickDrawGame";
import {GEM_BLITZ_KIND} from "./gemBlitz";
import {LINKS_KIND} from "./links";
import {SPRINT_KIND} from "./sprint2048";
import {SUDOKU_KIND} from "./sudokuMini";
import {WORD_BOMB_KIND} from "./wordBomb";
import {handlePlayWordBomb} from "./wordBombPlay";
import {WORD_GUESS_KIND} from "./wordGuess";
import {WORD_HUNT_KIND} from "./wordHunt";
import {
  handleAddGroupMemberByUid,
  handleCreateGroup,
  handleInviteToGroup,
  handleRespondToGroupInvite,
  type GroupTransaction,
} from "./groupInvites";
import {
  handleAnswerJoinRequest,
  handleOpenJoinLink,
  handleRequestToJoin,
  handleSetJoinLink,
  joinRequestCopy,
  type JoinLinkTransaction,
} from "./joinLinks";
import {nameInChat, profileChatName} from "./displayNames";
import {
  applyRateLimit,
  handleSearchUsersByName,
  SEARCH_RATE_LIMIT,
  SEARCH_RATE_WINDOW_MS,
  type ProfileRecord,
} from "./members";
import {
  chatKey,
  handleGetChatKeys,
  readableMessage,
  sealedMessageFields,
  sealedPreview,
} from "./messageCrypto";
import {
  handleReportUser,
  handleSetUserBlocked,
  REPORT_RATE_LIMIT,
  REPORT_RATE_WINDOW_MS,
  reportMediaPaths,
  reportNotification,
  reportNotifyUids,
  type ReportDocument,
} from "./moderation";
import {
  affectsCopies,
  removedMemberIds,
  sharedChatIds,
  stopSharingWithChat,
  syncProfileEvent,
} from "./profileEvents";
import {
  buildPushMessages,
  groupTokensByUid,
  isDirectChat,
  mutedUids,
  mentionCopy,
  mentionedMutedIds,
  mentionedUids,
  notificationCopy,
  senderPicture,
  staleTokensFromResponses,
  stringList,
  tokenEntries,
  uniqueTokens,
  UNREAD_FIELDS,
  unreadChatCount,
  unmutedRecipientIds,
  type ChatMessagePayload,
  type ChatPayload,
  type DeviceToken,
  type SenderPicture,
} from "./push";
import {itemChange, listChange, postListChange} from "./sharedListLines";
import {
  eventMessageId,
  isSystemMessageType,
  MEMBER_ADDED_TYPE,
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

/** Master key of the stored message text, 32 bytes in base64. See messageCrypto.ts. */
const messageKey = defineSecret("MESSAGE_KEY");

/**
 * Whether message text is stored encrypted: the server-only document config/messageEncryption,
 * set with firebase/scripts/message-encryption.mjs. Reading encrypted text always works.
 */
async function isEncryptionOn(): Promise<boolean> {
  const config = await getFirestore().collection("config").doc("messageEncryption").get();
  return config.get("enabled") === true;
}

/** The name to show for `uid` in `chat`, or "" when it isn't known. See displayNames.ts. */
async function displayNameFor(uid: string, chat: ChatPayload | undefined): Promise<string> {
  if (!uid) {
    return "";
  }
  const chosen = nameInChat(uid, chat);
  if (chosen) {
    return chosen;
  }
  const db = getFirestore();
  return profileChatName((await db.collection("publicProfiles").doc(uid).get()).data())
    || profileChatName((await db.collection("users").doc(uid).get()).data());
}

/** If the profile can't be loaded, the push goes out without a picture. */
async function pictureOf(uid: string): Promise<SenderPicture> {
  try {
    return senderPicture((await getFirestore().collection("publicProfiles").doc(uid).get()).data());
  } catch (error) {
    logger.warn("onMessageCreated: failed to load the sender's picture", {
      uid,
      error: error instanceof Error ? error.message : String(error),
    });
    return {};
  }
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
 * Unread chats per person, for the app icon badge. Someone whose count can't be loaded is
 * left out, so they still get the push.
 */
async function unreadCounts(uids: string[]): Promise<Map<string, number>> {
  const counts = new Map<string, number>();
  await Promise.all(uids.map(async (uid) => {
    try {
      const snap = await getFirestore()
        .collection("chats")
        .where("memberIds", "array-contains", uid)
        .select(...UNREAD_FIELDS)
        .get();
      counts.set(uid, unreadChatCount(snap.docs.map((doc) => doc.data()), uid));
    } catch (error) {
      logger.warn("onMessageCreated: failed to count unread chats", {
        uid,
        error: error instanceof Error ? error.message : String(error),
      });
    }
  }));
  return counts;
}

/** Each person's alert sound for this sender in this chat. If they can't be loaded, everyone hears the iPhone's own. */
async function alertSounds(
  uids: string[],
  chatId: string,
  senderId: string,
): Promise<Map<string, string>> {
  try {
    const db = getFirestore();
    const snaps = await db.getAll(...uids.map((uid) => db.collection("alertSoundSettings").doc(uid)));
    return new Map(snaps.map((snap) => [snap.id, alertSoundFor(snap.data(), chatId, senderId)]));
  } catch (error) {
    logger.warn("onMessageCreated: failed to load alert sounds", {
      chatId,
      error: error instanceof Error ? error.message : String(error),
    });
    return new Map();
  }
}

/**
 * Production FCM fan-out for new chat messages.
 * Loads chat members and the sender display name, skips the sender and muted
 * recipients (unless the message mentions them, which also gets them their own text), sends to registered device tokens with
 * each person's unread chat count as the badge and their own alert sound, and prunes stale
 * tokens.
 */
export const onMessageCreated = onDocumentCreated(
  {document: "chats/{chatId}/messages/{messageId}", secrets: [messageKey]},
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
    const message = readableMessage(
      snapshot.data() as ChatMessagePayload,
      () => chatKey(messageKey.value(), chatId),
    );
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
    if (mentionedMutedIds(chat, message).length > 0) {
      const blockedBy = await getFirestore().collection("blockedBy").doc(senderId).get();
      recipients.push(...mentionedMutedIds(chat, message, stringList(blockedBy.get("uids"))));
    }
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
    const senderName = await displayNameFor(senderId, chat);
    const copy = notificationCopy(chat, message, senderName);
    const mention = mentionCopy(chat, message, senderName);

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

    const deviceUids = [...new Set(devices.map((device) => device.uid))];
    const [badges, sounds, directSender] = await Promise.all([
      unreadCounts(deviceUids),
      alertSounds(deviceUids, chatId, senderId),
      isDirectChat(chat) ? pictureOf(senderId) : undefined,
    ]);
    const messages = buildPushMessages({
      devices,
      badges,
      sounds,
      title: copy.title,
      body: copy.body,
      ...(mention ? {mention: {uids: mentionedUids(message), ...mention}} : {}),
      chatId,
      messageId,
      senderId,
      sentAtMs: snapshot.createTime.toMillis(),
      mutedBy: chat.mutedBy,
      type: message.type,
      directSender,
    });

    const response = await getMessaging().sendEach(messages);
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
 * Encrypts text that an app wrote as plain text, in the message and the chat list preview:
 * app versions from before encryption, and a phone that has no key for the chat yet.
 */
export const onMessageWritten = onDocumentWritten(
  {document: "chats/{chatId}/messages/{messageId}", secrets: [messageKey], retry: true},
  async (event) => {
    const {chatId, messageId} = event.params;
    const key = () => chatKey(messageKey.value(), chatId);
    const after = event.data?.after;
    if (!after || !sealedMessageFields(after.data(), key) || !(await isEncryptionOn())) {
      return;
    }
    const db = getFirestore();
    const chatRef = db.collection("chats").doc(chatId);
    await db.runTransaction(async (tx) => {
      // Read again: it may have been edited or deleted since.
      const [message, chat] = await tx.getAll(after.ref, chatRef);
      const fields = sealedMessageFields(message.data(), key);
      const preview = sealedPreview(chat.get("lastMessageText"), key);
      if (fields) {
        tx.update(message.ref, fields);
      }
      if (preview) {
        tx.update(chatRef, {lastMessageText: preview});
      }
    });
    logger.info("onMessageWritten: encrypted", {chatId, messageId});
  },
);

/** The keys for the text of the caller's chats, and whether to encrypt new messages. */
export const getChatKeys = onCall({secrets: [messageKey]}, async (request) => {
  const response = await handleGetChatKeys(request, {
    listChatIds: async (uid) => (
      await getFirestore().collection("chats").where("memberIds", "array-contains", uid).select().get()
    ).docs.map((doc) => doc.id),
    isEncryptionOn,
    masterKey: () => messageKey.value(),
  });
  logger.info("getChatKeys", {uid: request.auth?.uid, chatCount: Object.keys(response.keys).length});
  return response;
});

/**
 * Posts "Kraig added Logan" in the thread when a group gains a member, whichever app or
 * version added them. Written here rather than by the app so it can't be forged: the rules
 * reject this message type from clients, and the adder comes from Firestore's own record of
 * who made the write, or from respondToGroupInvite's record of who invited them.
 *
 * Runs on every chat update (typing and read markers too), so it returns early without
 * reading anything unless memberIds grew. It never writes the chat document: the list
 * preview, unread state and badge stay about real messages.
 *
 * It also stops sharing the profile birthdays and events of people who left the chat.
 */
export const onChatMemberAdded = onDocumentUpdatedWithAuthContext(
  "chats/{chatId}",
  async (event) => {
    const after = event.data?.after;
    const chat = after?.data();
    const before = event.data?.before.data();
    for (const uid of removedMemberIds(before, chat)) {
      try {
        await stopSharingWithChat(getFirestore(), uid, event.params.chatId);
      } catch (error) {
        logger.error("onChatMemberAdded: profile events are still shared", {
          chatId: event.params.chatId,
          error: error instanceof Error ? error.message : String(error),
        });
      }
    }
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

    const label = async (uid: string) => memberLabel(await displayNameFor(uid, chat));
    const [actorLabel, addedLabels] = await Promise.all([
      actorId ? label(actorId) : null,
      Promise.all(addedIds.map(label)),
    ]);

    const messageRef = after.ref.collection("messages").doc(eventMessageId(MEMBER_ADDED_TYPE, event.id));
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
 * Posts "Kraig created the list Groceries" and the like in the thread. Like onChatMemberAdded,
 * it never writes the chat document, so the preview, unread state and badge don't change.
 */
export const onSharedListWritten = onDocumentWrittenWithAuthContext(
  {document: "chats/{chatId}/lists/{listId}", retry: true},
  async (event) => {
    const before = event.data?.before.data();
    const change = listChange(before, event.data?.after.data());
    if (!change) {
      return;
    }
    const {chatId, listId} = event.params;
    const result = await postListChange(getFirestore(), {
      chatId,
      listId,
      eventId: event.id,
      time: event.time,
      authId: event.authId,
      change,
      ...(change.kind === "deleted" ? {deletedTitle: String(before?.title ?? "")} : {}),
    }, displayNameFor);
    logger.info(`onSharedListWritten: ${result}`, {chatId, listId, kind: change.kind});
  },
);

/** Posts "Brenda added Milk to Groceries" and the like, combining quick changes. See sharedListLines.ts. */
export const onSharedListItemWritten = onDocumentWrittenWithAuthContext(
  {document: "chats/{chatId}/lists/{listId}/items/{itemId}", retry: true},
  async (event) => {
    const change = itemChange(event.data?.before.data(), event.data?.after.data());
    if (!change) {
      return;
    }
    const {chatId, listId} = event.params;
    const result = await postListChange(getFirestore(), {
      chatId,
      listId,
      eventId: event.id,
      time: event.time,
      authId: event.authId,
      change,
    }, displayNameFor);
    logger.info(`onSharedListItemWritten: ${result}`, {chatId, listId, kind: change.kind});
  },
);

/**
 * Server-only per-uid search counters. No rule matches this collection, so the
 * catch-all deny keeps clients from reading or resetting it.
 */
const SEARCH_RATE_LIMIT_COLLECTION = "searchRateLimits";
/** Same, for creating groups, sending invites and using join links. */
const INVITE_RATE_LIMIT_COLLECTION = "inviteRateLimits";

async function consumeQuota(
  collection: string,
  uid: string,
  limit = SEARCH_RATE_LIMIT,
  windowMs = SEARCH_RATE_WINDOW_MS,
): Promise<boolean> {
  const db = getFirestore();
  const ref = db.collection(collection).doc(uid);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const decision = applyRateLimit(snap.data(), Date.now(), limit, windowMs);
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

const groupDeps = {
  consumeInviteQuota: (uid: string) => consumeQuota(INVITE_RATE_LIMIT_COLLECTION, uid),
  runTransaction: <T>(fn: (tx: GroupTransaction & JoinLinkTransaction) => Promise<T>): Promise<T> => {
    const db = getFirestore();
    const chatRef = (chatId: string) => db.collection("chats").doc(chatId);
    const inviteRef = (chatId: string, uid: string) => chatRef(chatId).collection("invites").doc(uid);
    const requestRef = (chatId: string, uid: string) => chatRef(chatId).collection("joinRequests").doc(uid);
    // Members read the link here; joinLinks/{code} finds the group and is server-only.
    const linkRef = (chatId: string) => chatRef(chatId).collection("joinLink").doc("current");
    const codeRef = (code: string) => db.collection("joinLinks").doc(code);
    return db.runTransaction((tx) => fn({
      getChat: async (chatId) => (await tx.get(chatRef(chatId))).data(),
      getUser: async (uid) => (await tx.get(db.collection("users").doc(uid))).data(),
      getBlockedBy: async (uid) => (await tx.get(db.collection("blockedBy").doc(uid))).data(),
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
      deleteJoinRequest: (chatId, uid) => {
        tx.delete(requestRef(chatId, uid));
      },
      listJoinRequestUids: async (chatId) => (
        (await tx.get(chatRef(chatId).collection("joinRequests"))).docs.map((doc) => doc.id)
      ),
      createJoinRequest: (chatId, uid) => {
        tx.create(requestRef(chatId, uid), {chatId, uid, createdAt: FieldValue.serverTimestamp()});
      },
      getJoinCode: async (chatId) => (await tx.get(linkRef(chatId))).get("code"),
      getJoinCodeChatId: async (code) => (await tx.get(codeRef(code))).get("chatId"),
      createJoinLink: (chatId, code) => {
        tx.create(codeRef(code), {chatId, createdAt: FieldValue.serverTimestamp()});
        tx.create(linkRef(chatId), {code, createdAt: FieldValue.serverTimestamp()});
      },
      deleteJoinLink: (chatId, code) => {
        tx.delete(codeRef(code));
        tx.delete(linkRef(chatId));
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

/** Turns a group's join link on or off, for any member. */
export const setJoinLink = onCall(async (request) => {
  const response = await handleSetJoinLink(request, groupDeps);
  logger.info("setJoinLink", {uid: request.auth?.uid, enabled: response.code !== null});
  return response;
});

/** The group's name and where the caller stands, for someone who opened a join link. */
export const openJoinLink = onCall((request) => handleOpenJoinLink(request, groupDeps));

/** Pushes a notice about a chat that isn't a message, so it leaves the badge alone. */
async function sendChatNotice(
  uids: string[],
  copy: {title: string; body: string},
  chatId: string,
  type: string,
): Promise<void> {
  const db = getFirestore();
  const users = await db.getAll(...uids.map((uid) => db.collection("users").doc(uid)));
  const devices = uniqueTokens(users.flatMap((user) => tokenEntries(user.id, user.get("fcmTokens"))));
  if (devices.length === 0) {
    return;
  }
  const response = await getMessaging().sendEach(buildReminderMessages(devices, copy, chatId, type));
  await pruneStaleTokens(staleTokensFromResponses(devices, response.responses));
}

/** Pushes "Pat asked to join" to members, except those who muted the group or blocked that person. */
async function notifyJoinRequest(chatId: string, chat: ChatPayload, requesterUid: string): Promise<void> {
  const db = getFirestore();
  const blockedBy = stringList((await db.collection("blockedBy").doc(requesterUid).get()).get("uids"));
  const uids = unmutedRecipientIds(chat.memberIds, requesterUid, chat.mutedBy)
    .filter((uid) => !blockedBy.includes(uid));
  if (uids.length === 0) {
    return;
  }
  const copy = joinRequestCopy(chat.title, memberLabel(await displayNameFor(requesterUid, chat)));
  await sendChatNotice(uids, copy, chatId, "joinRequest");
}

/** Asks to join the group behind a link. A member has to approve. */
export const requestToJoin = onCall(async (request) => {
  const response = await handleRequestToJoin(request, {
    ...groupDeps,
    notifyMembers: async (chatId, chat, requesterUid) => {
      try {
        await notifyJoinRequest(chatId, chat, requesterUid);
      } catch (error) {
        logger.error("requestToJoin: could not notify the group", {
          chatId,
          error: error instanceof Error ? error.message : String(error),
        });
      }
    },
  });
  logger.info("requestToJoin", {uid: request.auth?.uid, status: response.status});
  return response;
});

/** Approves or declines a request to join, for any member. */
export const answerJoinRequest = onCall(async (request) => {
  const response = await handleAnswerJoinRequest(request, groupDeps);
  logger.info("answerJoinRequest", {uid: request.auth?.uid, joined: response.joined});
  return response;
});

/**
 * Deletes the caller's own account: profile, phone lookup, push tokens, photo, alert sounds, group
 * memberships, games and sign-in. See accountDeletion.ts for the order and what a retry does.
 */
export const deleteMyAccount = onCall({timeoutSeconds: 120}, async (request) => {
  const db = getFirestore();
  const response = await handleDeleteMyAccount(request, {
    deleteIdentity: (uid) => deleteIdentity(db, uid),
    deleteOwnFiles: async (uid) => {
      for (const folder of ["profilePhotos", "customAlertSounds"]) {
        await getStorage().bucket().deleteFiles({prefix: `${folder}/${uid}/`});
      }
    },
    leaveChats: (uid) => leaveChats(db, uid),
    leaveGames: (uid) => leaveGames(db, uid),
    deleteSignIn: (uid) => deleteSignIn(getAuth(), uid),
    onStepFailed: (uid, step, error) => {
      logger.error("deleteMyAccount: step failed", {
        uid,
        step,
        error: error instanceof Error ? error.message : String(error),
      });
    },
  });
  logger.info("deleteMyAccount: done", {uid: request.auth?.uid});
  return response;
});

/**
 * Blocks or unblocks a person for the caller. Writes both directions in one transaction:
 * blocks/{caller} (the caller's own list, which the app shows) and blockedBy/{target}
 * (which the rules check, and no client can read).
 */
export const setUserBlocked = onCall(async (request) => {
  const db = getFirestore();
  const response = await handleSetUserBlocked(request, {
    runTransaction: (fn) => db.runTransaction((tx) => fn({
      userExists: async (uid) => (await tx.get(db.collection("users").doc(uid))).exists,
      getList: async (collection, uid) => (await tx.get(db.collection(collection).doc(uid))).data(),
      setList: (collection, uid, uids) => {
        tx.set(db.collection(collection).doc(uid), {uids, updatedAt: FieldValue.serverTimestamp()});
      },
    })),
  });
  logger.info("setUserBlocked", {uid: request.auth?.uid, target: response.uid, blocked: response.blocked});
  return response;
});

/** Server-only per-uid report counters, like searchRateLimits. */
const REPORT_RATE_LIMIT_COLLECTION = "reportRateLimits";

/**
 * Keeps a copy of a reported photo, video or voice message, because deleting the message
 * deletes the original. No Storage rule matches reports/, so no client can read it.
 */
async function copyReportedMedia(reportId: string, report: ReportDocument): Promise<void> {
  const paths = reportMediaPaths(report);
  if (paths.length === 0) {
    return;
  }
  const bucket = getStorage().bucket();
  const copies: string[] = [];
  for (const path of paths) {
    const copy = `reports/${reportId}/${path.slice(path.lastIndexOf("/") + 1)}`;
    await bucket.file(path).copy(bucket.file(copy));
    copies.push(copy);
  }
  await getFirestore().collection("reports").doc(reportId).update({mediaCopies: copies});
}

/**
 * Pushes "New report" to the people listed in the server-only document config/reports
 * ({notifyUids: [uid]}). Without that document the report is still saved.
 */
async function notifyReportReviewers(report: ReportDocument): Promise<void> {
  const db = getFirestore();
  const uids = reportNotifyUids((await db.collection("config").doc("reports").get()).data());
  if (uids.length === 0) {
    logger.warn("reportUser: nobody to notify, config/reports has no notifyUids");
    return;
  }
  const snaps = await db.getAll(...uids.map((uid) => db.collection("users").doc(uid)));
  const devices = uniqueTokens(snaps.flatMap((snap) => tokenEntries(snap.id, snap.get("fcmTokens"))));
  if (devices.length === 0) {
    logger.warn("reportUser: the people to notify have no registered devices");
    return;
  }
  const notification = reportNotification(report);
  const result = await getMessaging().sendEachForMulticast({
    tokens: devices.map((device) => device.token),
    notification,
    android: {priority: "high", notification: {channelId: "messages", sound: "default"}},
    apns: {payload: {aps: {alert: notification, sound: "default"}}},
  });
  await pruneStaleTokens(staleTokensFromResponses(devices, result.responses));
}

/**
 * Saves a report about a person, or one of their messages, in the server-only `reports`
 * collection. The names, numbers and message are read here, not taken from the app, so a
 * report can't be made up, and editing or deleting the message later doesn't change it.
 */
export const reportUser = onCall({secrets: [messageKey]}, async (request) => {
  const db = getFirestore();
  const response = await handleReportUser(request, {
    consumeReportQuota: (uid) => consumeQuota(
      REPORT_RATE_LIMIT_COLLECTION, uid, REPORT_RATE_LIMIT, REPORT_RATE_WINDOW_MS,
    ),
    getChat: async (chatId) => (await db.collection("chats").doc(chatId).get()).data(),
    getMessage: async (chatId, messageId) => (
      await db.collection("chats").doc(chatId).collection("messages").doc(messageId).get()
    ).data(),
    getUser: async (uid) => (await db.collection("users").doc(uid).get()).data(),
    saveReport: async (report) => {
      // The message is copied as it is stored, so it's usually encrypted already.
      // firebase/scripts/message-encryption.mjs shows reports with readable text.
      const sealed = sealedMessageFields(report.message ?? undefined, () => (
        chatKey(messageKey.value(), report.chat.id)
      ));
      if (sealed && await isEncryptionOn()) {
        report = {...report, message: {...report.message, ...sealed}};
      }
      const ref = await db.collection("reports").add({...report, createdAt: FieldValue.serverTimestamp()});
      // The report is saved. Failing here would only make the person send it again.
      for (const [step, run] of [
        ["copy media", () => copyReportedMedia(ref.id, report)],
        ["notify", () => notifyReportReviewers(report)],
      ] as const) {
        try {
          await run();
        } catch (error) {
          logger.error(`reportUser: could not ${step}`, {
            reportId: ref.id,
            error: error instanceof Error ? error.message : String(error),
          });
        }
      }
      return ref.id;
    },
  });
  logger.info("reportUser", {uid: request.auth?.uid, reportId: response.reportId});
  return response;
});

/** Most reminders sent in one run. The rest go out in the next one, five minutes later. */
const REMINDERS_PER_RUN = 200;

/** Members of a chat to remind: those who haven't muted it. Nobody if `ownerUid` isn't in it. */
async function chatReminderRecipients(chatId: string, ownerUid?: string): Promise<string[]> {
  const db = getFirestore();
  const chat = (await db.collection("chats").doc(chatId).get()).data();
  const memberIds = stringList(chat?.memberIds);
  if (!chat || (ownerUid && !memberIds.includes(ownerUid))) {
    return [];
  }
  if (chat.isGroup !== true) {
    // Like messages, nothing from a 1:1 chat where one person blocked the other.
    for (const uid of memberIds) {
      const blocked = stringList((await db.collection("blocks").doc(uid).get()).get("uids"));
      if (memberIds.some((member) => blocked.includes(member))) {
        return [];
      }
    }
  }
  const muted = mutedUids(chat.mutedBy);
  return memberIds.filter((uid) => !muted.has(uid));
}

/**
 * Everyone to remind, once each, with the chat their reminder opens. `sharedWith` are the
 * chats a profile entry is shared with; its owner is always reminded, like of a private one.
 */
async function reminderRecipients(
  owner: {chatId: string} | {uid: string},
  sharedWith: string[],
): Promise<Map<string, string | undefined>> {
  if ("chatId" in owner) {
    return new Map((await chatReminderRecipients(owner.chatId)).map((uid) => [uid, owner.chatId]));
  }
  const recipients = new Map<string, string | undefined>([[owner.uid, undefined]]);
  for (const chatId of sharedWith) {
    for (const uid of await chatReminderRecipients(chatId, owner.uid)) {
      if (!recipients.has(uid)) {
        recipients.set(uid, chatId);
      }
    }
  }
  return recipients;
}

/** The most messages FCM takes in one call. */
const MAX_MESSAGES_PER_SEND = 500;

async function sendReminder(ref: DocumentReference, now: Date): Promise<void> {
  const db = getFirestore();
  // Moves remindAt on before sending, so an overlapping or repeated run can't send it twice.
  const reminder = await db.runTransaction(async (tx) => {
    const data = (await tx.get(ref)).data();
    if (!(data?.remindAt instanceof Timestamp) || data.remindAt.toDate() > now) {
      return undefined; // Deleted, changed or already sent since the query.
    }
    const event = parseEvent(data);
    const next = event && nextReminder(event, now);
    tx.update(ref, {remindAt: next ? Timestamp.fromDate(next) : FieldValue.delete()});
    const copy = event && reminderCopy(event, data.remindAt.toDate(), now);
    return copy && {copy, sharedWith: sharedChatIds(data)};
  });
  const owner = eventOwner(ref.path);
  if (!reminder || !owner) {
    return;
  }
  const recipients = await reminderRecipients(owner, reminder.sharedWith);
  if (recipients.size === 0) {
    return;
  }
  const users = await db.getAll(...[...recipients.keys()].map((uid) => db.collection("users").doc(uid)));
  const devices = uniqueTokens(users.flatMap((user) => tokenEntries(user.id, user.get("fcmTokens"))));
  let successCount = 0;
  let failureCount = 0;
  for (let start = 0; start < devices.length; start += MAX_MESSAGES_PER_SEND) {
    const batch = devices.slice(start, start + MAX_MESSAGES_PER_SEND);
    const messages = batch.flatMap((device) => (
      buildReminderMessages([device], reminder.copy, recipients.get(device.uid))
    ));
    const response = await getMessaging().sendEach(messages);
    await pruneStaleTokens(staleTokensFromResponses(batch, response.responses));
    successCount += response.successCount;
    failureCount += response.failureCount;
  }
  if (devices.length > 0) {
    logger.info("sendEventReminders: sent", {eventId: ref.id, successCount, failureCount});
  }
}

/**
 * Keeps the copies of a profile birthday or event in step with the original, in the chats its
 * owner shares it with. See profileEvents.ts. Tried again when it fails, so an entry can't
 * stay visible in a chat it's no longer shared with.
 */
export const onProfileEventWritten = onDocumentWritten(
  {document: "users/{uid}/events/{eventId}", retry: true},
  async (event) => {
    const before = event.data?.before.data();
    if (!affectsCopies(before, event.data?.after.data())) {
      return;
    }
    await syncProfileEvent(getFirestore(), event.params.uid, event.params.eventId, sharedChatIds(before));
  },
);

/** Pushes the reminders for birthdays and events that are due. See events.ts. */
export const sendEventReminders = onSchedule(
  {schedule: "every 5 minutes", timeoutSeconds: 300, maxInstances: 1},
  async () => {
    const now = new Date();
    const due = await getFirestore()
      .collectionGroup("events")
      .where("remindAt", "<=", Timestamp.fromDate(now))
      .orderBy("remindAt")
      .limit(REMINDERS_PER_RUN)
      .get();
    for (const doc of due.docs) {
      try {
        await sendReminder(doc.ref, now);
      } catch (error) {
        logger.error("sendEventReminders: reminder failed", {
          eventId: doc.id,
          error: error instanceof Error ? error.message : String(error),
        });
      }
    }
  },
);

/** What a new card needs that isn't part of the game: its starter's name, and whether to encrypt it. */
interface CardSettings {
  /** Their profile's name. One they chose for the chat goes before it. */
  starterName: string;
  encrypt: boolean;
}

function gameDeps(card: CardSettings = {starterName: "", encrypt: false}) {
  const db = getFirestore();
  const chatRef = (chatId: string) => db.collection("chats").doc(chatId);
  const messageRef = (chatId: string, gameId: string) => chatRef(chatId).collection("messages").doc(gameId);
  const gameRef = (chatId: string, gameId: string) => chatRef(chatId).collection("games").doc(gameId);
  const resultsRef = (chatId: string, gameId: string) => gameRef(chatId, gameId).collection("results").doc("current");
  const secretsRef = (chatId: string, gameId: string) => db.collection("gameSecrets").doc(gameSecretsId(chatId, gameId));
  const historyRef = (chatId: string) => db.collection("triviaHistory").doc(chatId);
  const wordHistoryRef = (chatId: string) => db.collection("wordGuessHistory").doc(chatId);
  const latestRef = (chatId: string, kind: LatestKind) => db.collection(`${kind}History`).doc(chatId);
  const startCountRef = (uid: string) => db.collection("gameRateLimits").doc(uid);
  let chat: ChatPayload | undefined;
  return {
    now: () => new Date(),
    random: Math.random,
    runTransaction: <T>(fn: (tx: QuickDrawTransaction) => Promise<T>): Promise<T> => db.runTransaction((tx) => fn({
      getChat: async (chatId) => (chat = (await tx.get(chatRef(chatId))).data()),
      deletedAmong: async (uids) => (
        (await tx.getAll(...uids.map((uid) => db.collection("deletedAccounts").doc(uid))))
          .filter((marker) => marker.exists).map((marker) => marker.id)
      ),
      getBlocked: async (uid) => stringList((await tx.get(db.collection("blocks").doc(uid))).get("uids")),
      getCard: async (chatId, gameId) => (await tx.get(messageRef(chatId, gameId))).data(),
      getGame: async (chatId, gameId) => (await tx.get(gameRef(chatId, gameId))).data(),
      getResults: async (chatId, gameId) => (await tx.get(resultsRef(chatId, gameId))).data(),
      getSecrets: async (chatId, gameId) => (await tx.get(secretsRef(chatId, gameId))).data(),
      getQuestionIds: async () => questionLists((await tx.get(db.collection("config").doc("trivia"))).data()),
      getQuestions: async (ids) => (
        (await tx.getAll(...ids.map((id) => db.collection("triviaQuestions").doc(id)))).map((doc) => doc.data())
      ),
      getHistory: async (chatId) => questionLists((await tx.get(historyRef(chatId))).data()),
      getWordHistory: async (chatId) => {
        const history = await tx.get(wordHistoryRef(chatId));
        // Not there in a chat that last played before there was one game a day.
        return {words: stringList(history.get("words")), latest: history.get("latest") as DailyGame | undefined};
      },
      getLatest: async (chatId, kind) => (await tx.get(latestRef(chatId, kind))).get("latest") as DailyGame | undefined,
      getStartCount: async (uid) => (await tx.get(startCountRef(uid))).data(),
      createGame: (game) => {
        const {chatId, kind, starterUid, finishBy} = game;
        const {name, card: textOf} = GAME_TEXTS[kind];
        // The card and its game share an id, so either leads to the other.
        const {id: gameId} = chatRef(chatId).collection("messages").doc();
        const key = () => chatKey(messageKey.value(), chatId);
        const message = {
          senderId: starterUid,
          type: "text",
          text: textOf(nameInChat(starterUid, chat) || card.starterName),
          game: {id: gameId, kind, ...(game.kind === GAME_KIND ? {level: game.level} : {})},
          createdAt: FieldValue.serverTimestamp(),
        };
        tx.create(messageRef(chatId, gameId), {
          ...message,
          ...(card.encrypt ? sealedMessageFields(message, key) : {}),
        });
        tx.update(chatRef(chatId), {
          lastMessageText: (card.encrypt ? sealedPreview(name, key) : null) ?? name,
          lastMessageSenderId: starterUid,
          lastMessageAt: FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
        });
        tx.create(gameRef(chatId, gameId), {
          kind,
          status: "open",
          playerIds: [],
          playedIds: [],
          createdAt: FieldValue.serverTimestamp(),
          finishBy: Timestamp.fromDate(finishBy),
          ...(game.kind === WORD_BOMB_KIND ? {bomb: game.bomb} : {}),
          ...(game.kind === QUICK_DRAW_KIND ? {live: NEW_LIVE} : {}),
        });
        if (game.kind === QUICK_DRAW_KIND) {
          tx.create(resultsRef(chatId, gameId), {scores: {}, rounds: 0});
          tx.create(secretsRef(chatId, gameId), {chatId, gameId, pack: game.pack, drewIn: {}});
        } else if (game.kind === GAME_KIND) {
          const {questions} = game;
          tx.create(resultsRef(chatId, gameId), {questions, scores: {}});
          tx.create(secretsRef(chatId, gameId), {chatId, gameId, questions, picks: {}});
        } else if (game.kind === GEM_BLITZ_KIND) {
          const {seed} = game;
          tx.create(resultsRef(chatId, gameId), {seed, scores: {}});
          tx.create(secretsRef(chatId, gameId), {chatId, gameId, seed});
        } else if (game.kind === WORD_HUNT_KIND) {
          const {grid} = game;
          tx.create(resultsRef(chatId, gameId), {grid, scores: {}, bestWords: {}});
          tx.create(secretsRef(chatId, gameId), {chatId, gameId, grid, startedAt: {}, words: {}});
        } else if (game.kind === LINKS_KIND) {
          const {groups, words} = game;
          tx.create(resultsRef(chatId, gameId), {groups, patterns: {}, seconds: {}});
          tx.create(secretsRef(chatId, gameId), {chatId, gameId, groups, words, startedAt: {}, guesses: {}});
        } else if (game.kind === SPRINT_KIND) {
          const {seed} = game;
          tx.create(resultsRef(chatId, gameId), {seed, scores: {}, topTiles: {}});
          tx.create(secretsRef(chatId, gameId), {chatId, gameId, seed, startedAt: {}});
        } else if (game.kind === SUDOKU_KIND) {
          const {puzzle, solution} = game;
          tx.create(resultsRef(chatId, gameId), {puzzle, solution, seconds: {}, mistakes: {}, hints: {}});
          tx.create(secretsRef(chatId, gameId), {chatId, gameId, puzzle, solution, startedAt: {}});
        } else if (game.kind === WORD_GUESS_KIND) {
          const {word} = game;
          tx.create(resultsRef(chatId, gameId), {word, patterns: {}});
          tx.create(secretsRef(chatId, gameId), {chatId, gameId, word, guesses: {}});
        }
        return gameId;
      },
      setHistory: (chatId, lists) => {
        tx.set(historyRef(chatId), {...lists, updatedAt: FieldValue.serverTimestamp()}, {merge: true});
      },
      setWordHistory: (chatId, words, latest) => {
        tx.set(wordHistoryRef(chatId), {words, latest, updatedAt: FieldValue.serverTimestamp()});
      },
      setLatest: (chatId, kind, latest) => {
        // Merged, because Quick Draw also keeps a chat's words there.
        tx.set(latestRef(chatId, kind), {latest, updatedAt: FieldValue.serverTimestamp()}, {merge: true});
      },
      setStartCount: (uid, state) => {
        tx.set(startCountRef(uid), {...state, updatedAt: FieldValue.serverTimestamp()});
      },
      setRematch: (chatId, gameId, rematchGameId) => {
        tx.update(gameRef(chatId, gameId), {rematchGameId});
      },
      addPlayer: (chatId, gameId, uid) => {
        tx.update(gameRef(chatId, gameId), {playerIds: FieldValue.arrayUnion(uid)});
      },
      saveAnswers: (chatId, gameId, uid, picks, score) => {
        tx.update(gameRef(chatId, gameId), {playedIds: FieldValue.arrayUnion(uid)});
        tx.update(resultsRef(chatId, gameId), new FieldPath("scores", uid), score);
        tx.update(secretsRef(chatId, gameId), new FieldPath("picks", uid), picks);
      },
      saveGuesses: (chatId, gameId, uid, guesses) => {
        tx.update(secretsRef(chatId, gameId), new FieldPath("guesses", uid), guesses);
      },
      savePattern: (chatId, gameId, uid, marks) => {
        tx.update(gameRef(chatId, gameId), {playedIds: FieldValue.arrayUnion(uid)});
        tx.update(resultsRef(chatId, gameId), new FieldPath("patterns", uid), marks);
      },
      saveScore: (chatId, gameId, uid, score) => {
        tx.update(gameRef(chatId, gameId), {playedIds: FieldValue.arrayUnion(uid)});
        tx.update(resultsRef(chatId, gameId), new FieldPath("scores", uid), score);
      },
      saveStart: (chatId, gameId, uid, startedAt) => {
        tx.update(secretsRef(chatId, gameId), new FieldPath("startedAt", uid), startedAt);
      },
      saveHunt: (chatId, gameId, uid, {words, score, bestWord}) => {
        tx.update(gameRef(chatId, gameId), {playedIds: FieldValue.arrayUnion(uid)});
        tx.update(resultsRef(chatId, gameId), new FieldPath("scores", uid), score);
        if (bestWord) {
          tx.update(resultsRef(chatId, gameId), new FieldPath("bestWords", uid), bestWord);
        }
        tx.update(secretsRef(chatId, gameId), new FieldPath("words", uid), words);
      },
      saveLinksGuesses: (chatId, gameId, uid, guesses) => {
        tx.update(secretsRef(chatId, gameId), new FieldPath("guesses", uid), guesses);
      },
      saveLinks: (chatId, gameId, uid, patterns, seconds) => {
        tx.update(gameRef(chatId, gameId), {playedIds: FieldValue.arrayUnion(uid)});
        tx.update(resultsRef(chatId, gameId), new FieldPath("patterns", uid), patterns, new FieldPath("seconds", uid), seconds);
      },
      saveSprint: (chatId, gameId, uid, {score, topTile}) => {
        tx.update(gameRef(chatId, gameId), {playedIds: FieldValue.arrayUnion(uid)});
        tx.update(resultsRef(chatId, gameId), new FieldPath("scores", uid), score, new FieldPath("topTiles", uid), topTile);
      },
      saveSudoku: (chatId, gameId, uid, {seconds, mistakes, hints}) => {
        tx.update(gameRef(chatId, gameId), {playedIds: FieldValue.arrayUnion(uid)});
        tx.update(
          resultsRef(chatId, gameId),
          new FieldPath("seconds", uid), seconds, new FieldPath("mistakes", uid), mistakes, new FieldPath("hints", uid), hints,
        );
      },
      saveBomb: (chatId, gameId, {finishBy, ...game}) => {
        tx.update(gameRef(chatId, gameId), {...game, ...(finishBy ? {finishBy: Timestamp.fromDate(finishBy)} : {})});
      },
      finishGame: (chatId, gameId) => {
        tx.update(gameRef(chatId, gameId), {status: "finished", finishBy: FieldValue.delete()});
      },
      getWatching: async (chatId, gameId) => Object.fromEntries(
        (await tx.get(gameRef(chatId, gameId).collection("watching"))).docs
          .map((doc) => [doc.id, (doc.get("at") as Timestamp).toMillis()]),
      ),
      getDrawnWords: async (chatId) => stringList((await tx.get(latestRef(chatId, QUICK_DRAW_KIND))).get("words")),
      setDrawnWords: (chatId, words) => {
        tx.set(latestRef(chatId, QUICK_DRAW_KIND), {words, updatedAt: FieldValue.serverTimestamp()}, {merge: true});
      },
      setWatching: (chatId, gameId, uid) => {
        tx.set(gameRef(chatId, gameId).collection("watching").doc(uid), {at: FieldValue.serverTimestamp()});
      },
      stopWatching: (chatId, gameId, uid) => {
        tx.delete(gameRef(chatId, gameId).collection("watching").doc(uid));
      },
      saveDraw: (chatId, gameId, {live, finishBy, playedIds, secrets}) => {
        const {endsAt} = live;
        tx.update(gameRef(chatId, gameId), {
          live: {...live, ...(endsAt === undefined ? {} : {endsAt: Timestamp.fromMillis(endsAt)})},
          ...(finishBy ? {finishBy: Timestamp.fromDate(finishBy)} : {}),
          ...(playedIds ? {playedIds} : {}),
        });
        tx.update(resultsRef(chatId, gameId), {scores: live.scores, rounds: live.round});
        if (secrets) {
          tx.update(secretsRef(chatId, gameId), {...secrets});
        }
      },
      addDrawGuess: (chatId, gameId, guess) => {
        tx.create(gameRef(chatId, gameId).collection("guesses").doc(), {...guess, createdAt: FieldValue.serverTimestamp()});
      },
    })),
  };
}

/** Pushes "Logan won Trivia with 8 out of 10". The game has ended by now, so a failure is only logged. */
async function announceResult({kind, chatId, gameId, title, recipients, winners, score}: GameEnding): Promise<void> {
  if (recipients.length === 0) {
    return;
  }
  try {
    const chat = (await getFirestore().collection("chats").doc(chatId).get()).data();
    const body = GAME_TEXTS[kind].result(await Promise.all(winners.map((uid) => displayNameFor(uid, chat))), score);
    await sendChatNotice(recipients, {title, body}, chatId, "gameResult");
    logger.info("announceResult: sent", {chatId, gameId, recipientCount: recipients.length});
  } catch (error) {
    logger.error("announceResult: could not send", {
      chatId,
      gameId,
      error: error instanceof Error ? error.message : String(error),
    });
  }
}

/** Starts a game of Trivia, or today's Word Guess, Gem Blitz, Word Hunt, Links, 2048 Sprint or Sudoku Mini, or a game of Word Bomb or Quick Draw, in a chat the caller is in. onMessageCreated tells the others. See games.ts. */
export const startGame = onCall({secrets: [messageKey]}, async (request) => {
  const {chatId, kind} = request.data ?? {};
  const [starterName, encrypt, lastDrawing] = await Promise.all([
    displayNameFor(request.auth?.uid ?? "", undefined),
    isEncryptionOn(),
    kind === QUICK_DRAW_KIND ? lastQuickDraw(chatId) : undefined,
  ]);
  const response = await handleStartGame(request, gameDeps({starterName, encrypt}));
  logger.info("startGame", {chatId, ...response});
  if (lastDrawing && lastDrawing !== response.gameId) {
    await cleanUpOldVoice(chatId, lastDrawing);
  }
  return response;
});

async function lastQuickDraw(chatId: unknown): Promise<string | undefined> {
  try {
    const history = await getFirestore().collection(`${QUICK_DRAW_KIND}History`).doc(chatId as string).get();
    return (history.get("latest") as {gameId: string} | undefined)?.gameId;
  } catch {
    // Not the ID of a chat, which handleStartGame says better.
    return undefined;
  }
}

/** Long enough for an app to have said again that it is there, or to have picked up a signal. */
const OLD_VOICE_MS = 60_000;

/**
 * Deletes what the voice chat of an earlier game of Quick Draw left behind: people whose app was
 * closed without leaving, and signals nobody picked up. Others may still be talking there, at the
 * scores, so only what is old goes. A failure is only logged.
 */
async function cleanUpOldVoice(chatId: string, gameId: string): Promise<void> {
  const game = getFirestore().collection("chats").doc(chatId).collection("games").doc(gameId);
  const before = Timestamp.fromMillis(Date.now() - OLD_VOICE_MS);
  try {
    const old = await Promise.all([
      game.collection("voice").where("at", "<", before).get(),
      game.collection("voiceSignals").where("createdAt", "<", before).get(),
    ]);
    await Promise.all(old.flatMap(({docs}) => docs).map(({ref}) => ref.delete()));
  } catch (error) {
    logger.warn("cleanUpOldVoice: could not delete", {
      chatId, gameId, error: error instanceof Error ? error.message : String(error),
    });
  }
}

/** Gives the caller a place and the questions without the answers, their board of Word Guess or Links, the seed of Gem Blitz or 2048 Sprint, the grid of Word Hunt or the puzzle of Sudoku Mini. */
export const joinGame = onCall(async (request) => {
  const response = await handleJoinGame(request, gameDeps());
  logger.info("joinGame", {
    chatId: request.data.chatId, gameId: request.data.gameId, hasPlayed: "result" in response,
  });
  return response;
});

/** Scores the caller's answers, moves, words or board, once, and ends the game when everyone who can play has. */
export const submitGame = onCall(async (request) => {
  const response = await handleSubmitGame(request, {...gameDeps(), announce: announceResult});
  const {result} = response;
  const {score: claimed} = request.data;
  if (typeof claimed === "number" && "score" in result && claimed !== result.score) {
    // The app plays by other rules than the server, someone made up a score, or this is a second try.
    logger.warn("submitGame: score differs", {
      chatId: request.data.chatId, gameId: request.data.gameId, claimed, score: result.score,
    });
  }
  logger.info("submitGame", {
    chatId: request.data.chatId,
    gameId: request.data.gameId,
    playedCount: Object.keys("scores" in result ? result.scores : result.seconds).length,
    finished: result.finished,
  });
  return response;
});

/** Judges one guess at the word of a game of Word Guess. */
export const guessWord = onCall(async (request) => {
  const response = await handleGuessWord(request, {...gameDeps(), announce: announceResult});
  // Never the guess or the marks: they give the word away.
  logger.info("guessWord", {
    chatId: request.data.chatId, gameId: request.data.gameId, hasPlayed: "result" in response,
  });
  return response;
});

/** Judges one try at a group of a game of Links. */
export const guessLinks = onCall(async (request) => {
  const response = await handleGuessLinks(request, {...gameDeps(), announce: announceResult});
  // Never the words: they give the groups away.
  logger.info("guessLinks", {
    chatId: request.data.chatId, gameId: request.data.gameId, hasPlayed: "result" in response,
  });
  return response;
});

/** Joins, leaves or plays a game of Word Bomb. Everyone sees what comes of it in the game's document. */
export const playWordBomb = onCall(async (request) => {
  const response = await handlePlayWordBomb(request, gameDeps());
  logger.info("playWordBomb", {
    chatId: request.data.chatId, gameId: request.data.gameId, action: request.data.action, problem: response.problem ?? null,
  });
  return response;
});

/**
 * Deletes the strokes, guesses and drafts of a game of Quick Draw. A failure is only logged: they do no harm.
 * `voice` stays at the end, because people talk on while they look at the scores.
 */
async function cleanUpQuickDraw(chatId: string, gameId: string, beforeRound?: number): Promise<void> {
  const db = getFirestore();
  const game = db.collection("chats").doc(chatId).collection("games").doc(gameId);
  try {
    if (beforeRound === undefined) {
      await Promise.all(["strokes", "guesses", "drafts", "watching", "voiceSignals"].map((name) => db.recursiveDelete(game.collection(name))));
      return;
    }
    const old = await Promise.all(
      ["strokes", "guesses", "drafts"].map((name) => game.collection(name).where("round", "<", beforeRound).get()),
    );
    const writer = db.bulkWriter();
    old.flatMap(({docs}) => docs).forEach(({ref}) => void writer.delete(ref).catch(() => undefined));
    await writer.close();
  } catch (error) {
    logger.warn("cleanUpQuickDraw: could not delete", {
      chatId, gameId, error: error instanceof Error ? error.message : String(error),
    });
  }
}

/** Joining, guessing and going on in a game of Quick Draw. See quickDrawGame.ts. */
export const playQuickDraw = onCall(async (request) => {
  const reply = await handlePlayQuickDraw(request, {...gameDeps(), announce: announceResult, cleanUp: cleanUpQuickDraw});
  // Never the word or the guess.
  logger.info("playQuickDraw", {
    chatId: request.data.chatId, gameId: request.data.gameId, action: request.data.action, round: reply.round,
  });
  return reply;
});

/** Most games ended in one run. The rest end in the next one, five minutes later. */
const GAMES_PER_RUN = 200;

/** Ends the games that started a day ago, and games of Word Bomb nobody plays any more. */
export const finishGames = onSchedule(
  {schedule: "every 5 minutes", timeoutSeconds: 300, maxInstances: 1},
  async () => {
    const due = await getFirestore()
      .collectionGroup("games")
      .where("finishBy", "<=", Timestamp.now())
      .orderBy("finishBy")
      .limit(GAMES_PER_RUN)
      .get();
    for (const doc of due.docs) {
      const chatId = doc.ref.parent.parent?.id ?? "";
      try {
        const ending = await finishDueGame(chatId, doc.id, gameDeps());
        if (doc.get("kind") === QUICK_DRAW_KIND) {
          await cleanUpQuickDraw(chatId, doc.id);
        }
        if (ending) {
          await announceResult(ending);
        }
      } catch (error) {
        logger.error("finishGames: could not end a game", {
          chatId,
          gameId: doc.id,
          error: error instanceof Error ? error.message : String(error),
        });
      }
    }
    if (due.size > 0) {
      logger.info("finishGames", {dueCount: due.size});
    }
  },
);
