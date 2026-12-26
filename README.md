# Circumvent

Circumvent v1 is a private family messaging app with native clients and a Firebase backend.

- **iOS:** SwiftUI (`ios/`), bundle ID `com.ktw.circumvent`, Apple Team ID `USSGBV55CM`
- **Android:** Kotlin + Jetpack Compose (`android/`), application ID `com.ktw.circumvent`
- **Backend:** Firebase project `circumvent-ktw` (`firebase/`)

v1 covers Phone SMS Auth, Firestore, Storage, FCM/APNs, Crashlytics, text/image/basic video messages, typing indicators, read receipts, and tapbacks (any emoji).

This repository includes the M0 scaffold, **M1** (phone auth, profiles, 1:1/group chats, and real-time text messaging), and **M2** (typing indicators, read receipts, tapbacks, mute, and push notifications), and **M3 on iOS** (photo and basic video sharing, also on Android). Builds and tests run locally. There is no GitHub Actions CI.

## Directory layout

```
.
├── README.md
├── ios/                      Native SwiftUI app + CircumventTests
│   ├── Circumvent.xcodeproj
│   └── Circumvent/           App sources, assets, GoogleService-Info.plist
├── android/                  Native Kotlin / Compose app + unit tests
│   ├── app/                  application module, google-services.json
│   ├── kraigkit/             KraigKit for Android, shared with Kraig's other apps (git submodule)
│   └── gradle/               Version catalog + wrapper
└── firebase/                 Rules, indexes, emulators, Cloud Functions
    ├── firestore.rules
    ├── firestore.indexes.json
    ├── storage.rules
    ├── tests/                Firestore + Storage Security Rules tests
    └── functions/            TypeScript Cloud Functions v2
```

Firebase client config files are committed because this is a private repo and local builds need them:

- `ios/Circumvent/GoogleService-Info.plist`
- `android/app/google-services.json`

The Android build needs the `android/kraigkit` submodule. Run this once in every new clone or worktree, or Gradle stops with a message saying so:

```bash
git submodule update --init
```

The submodule is built with `android/kraigkit.gradle.kts` instead of its own build file, which doesn't work with this app's newer Kotlin. When moving to a newer kit, copy any dependency changes there.

## M1 behavior

- Phone SMS sign-in with US `+1` default formatting and international `+` numbers. Firebase Auth test numbers work with the normal verification flow.
- First-time users create a display name and avatar color. Profiles live in `users/{uid}`, public name/color cards in `publicProfiles/{uid}`, and phone lookup in `phoneNumbers/{e164}`.
- Chat list is a real-time query of `chats` where `memberIds` contains the signed-in uid, ordered by `updatedAt`.
- 1:1 chats use deterministic IDs (`{smallerUid}_{largerUid}`) so both people share one thread.
- Group chats support a name, member list, invite by name or phone number, rename, and leave.
- Nobody is put in a group without agreeing. Groups are created by the `createGroup` function with only the creator in them; `inviteToGroup` writes `chats/{chatId}/invites/{uid}`, the invited person sees Join and Decline on their chat list, and `respondToGroupInvite` adds them when they accept. The rules don't let any client create a group or add a member.
- A group can have one join link and QR code, off until a member creates it in Group info (`setJoinLink`). Opening it shows only the group's name; `requestToJoin` saves `chats/{chatId}/joinRequests/{uid}` and notifies the members, and the person joins when any member approves (`answerJoinRequest`). Turning the link off kills that code for good. The link is `https://circumvent-ktw.web.app/join#CODE`, a static page (`firebase/public/join.html`, Firebase Hosting) with a button that opens `yakyak://join/CODE`. It isn't a universal link, so the page always opens first.
- iPhone and iPad (iOS 18.2 and later): Yak Yak can be picked in Settings > Apps > Default Apps > Messaging (entitlement `com.apple.developer.messaging-app` and the `im` URL scheme). `im:NUMBER` opens the 1:1 chat when the number belongs to someone on Yak Yak; other numbers and `im:EMAIL` go to Messages as `sms:` (`IMLink`).
- Phone numbers are private: chats no longer store them and the apps never show another person's. `memberPhones` is a leftover from builds up to 15, cleared by `firebase/scripts/clear-member-phones.mjs`.
- Text messages write to `chats/{chatId}/messages/{messageId}` and update last-message metadata. Firestore offline persistence is enabled on both clients.

## M2 behavior

- Typing indicators write `{updatedAt}` to `chats/{chatId}/typing/{uid}` at most every 5 seconds while composing, delete it on send/empty/leave (only if this device wrote it), and expire on readers after 8.5 seconds. Only the open chat listens to them. Older app versions write `typingAt.{uid}` on the chat itself, which costs a read per member each time; Android still shows those.
- Read receipts write `lastReadAt.{uid}` when a thread is open and has something new from someone else, was marked unread, or is opened for the first time (Android: `ReadReceiptLogic.needsMarkRead`). The latest outgoing message shows Delivered/Read, unread chats get a list badge, and the iOS app icon badge shows the number of unread chats, not counting muted ones. The app sets it while open, and `onMessageCreated` sends each person's count with a push.
- **Voice messages** never say "Read". On `chats/{chatId}/messages/{id}`, `playedBy` is a map of uid to the server time that person first played it. Everyone but the sender writes `playedBy.{uid}` themselves, once, when the sound starts (also when it plays by itself in Live Mode), and skips it when their entry is there. The status under the latest outgoing message is then "Played by …" ("Played" in a 1:1 chat); before anyone played it, "Seen by …" or "Seen", from `lastReadAt`. Android: `ReadReceiptLogic.statusText`, `VoicePlayer.reportPlayed`. Deploy the Firestore rules first. Deleting a message clears `playedBy`; app versions that don't know it may leave it.
- **Mark as Unread** (Android: press and hold a chat in the list) writes `markedUnreadAt.{uid}`. The chat is unread for that person while this is later than their `lastReadAt`, also when they wrote last. `lastReadAt` stays as it was, so nobody's "Read" goes away, and opening the chat on any app version ends it. `unreadChatCount` counts these chats in the badge.
- **Delete a chat** (swipe its row left, or press and hold it > Delete) only takes it off that person's list, by writing `hiddenAt.{uid}`. It is back, with all its messages, once `lastMessageAt` is later than that, or when they open the chat again (New Chat, a bookmark), which removes the entry. On iPhone, starting a group with the same people as a deleted one opens that one. The app writes the time of the last message it knows of, rounded up, rather than the server's time, so messages that arrived while the phone was offline are never hidden unseen. A hidden chat doesn't count in the badge.
- **Bookmarks** (Android: press and hold a message > Bookmark; the list opens from the top of the chat list) are private: `users/{uid}/bookmarks/{messageId}` with only `chatId` and `createdAt`. Tapping one opens the chat at that message. They are deleted with the account.
- **Pinned chats** (iPhone: swipe a chat to the right, or press and hold it > Pin; Android: press and hold > Pin) are a grid of avatars above the chat list, without a maximum, and aren't repeated in the list. Hold a tile for its menu, or hold and move it to change the order. Settings > Pinned Chats has 3, 4 or 5 across. It is all in `users/{uid}/settings/chatList`, for all apps: `pinnedChatIds` (in order) and `pinnedColumns` (missing means 4). Apps write one field at a time with merge, pin and unpin with `arrayUnion` and `arrayRemove`, and keep ids of chats that aren't in the list when they save a new order. A pinned chat that is deleted from the list comes back pinned. Deleted with the account. On iPhone an unread pinned chat has a badge with the number of new messages (99+ at most), or a dot when it was only marked as unread. No document has that number: the app listens to at most the newest 100 messages after `lastReadAt` (or `hiddenAt`), only for pinned chats that are unread (`PinnedUnreadCounts`). On Android a pinned chat has its number of unread messages on the avatar (`UnreadCounts.kt`, up to "99+"; messages after `lastReadAt` and after your own last one, not counting system lines), or a dot when it was only marked as unread. The chat document has no such number, so the app listens to the unread messages of pinned chats while the chat list is on screen.
- Long-press a bubble to tap back with 👍 ❤️ 😂. Reactions live on `messages/{messageId}.reactions.{uid}` and can be toggled or switched.
- On iOS the same long-press menu has Copy and Select Text for text messages (Select Text opens the message with the iOS selection handles), and Delete on your own messages. Bookmark is in it as well; the list opens from the bookmark button above the chat list. Mark as Unread is there on iOS too: swipe a chat to the right, or press and hold it.
- Chat Info includes Mute/Unmute via `mutedBy.{uid}`. Muted chats show a bell-slash icon and skip push fan-out.
- After sign-in, iOS and Android register FCM tokens on `users/{uid}.fcmTokens` and remove the device token on Sign Out. Notification taps deep-link to `chatId`.
- Opening a chat on Android clears its notifications, and messages read on another device clear theirs. The functions name each one with a tag (`chatNotificationTag` in `push.ts`, `ChatNotificationTag.kt`), because Android shows pushes itself while the app is closed. Event reminders have no tag and stay.
- **Mentions on Android** (`MessageMentions.kt`, `MentionStrip.kt`): in groups, a member's name in a message mentions them, with or without an `@`. The message's `mentions` map (uid -> name as written) is the same as the iPhone's, and the matching rules in `MessageMentions.swift` have to stay the same. While a name is typed, a strip above the message box suggests members; when a name was detected without an `@`, it offers to keep it as plain text.
- The `onMessageCreated` Cloud Function sends APNs/FCM payloads, excludes the sender and muted members, and prunes invalid tokens.

## Encrypted messages

The text of messages is stored encrypted, so the Firebase console shows no readable messages: `text` and the `poll` question and choices of a message, `lastMessageText` of a chat, and the message copied into a report. Photos, videos, voice messages, GIFs, names, lists and events are not encrypted, nor is a preview the app made up, such as "Photo".

This is **not** end-to-end encryption. The master key is the secret `MESSAGE_KEY` in Secret Manager, and anyone who can read that secret can read the messages. Each chat has its own key, worked out from the master key and the chat's ID. The `getChatKeys` function gives members the keys of their own chats; the iPhone keeps them in the keychain (shared with the share extension), so reading and writing work offline. Android keeps them in a file encrypted with an Android Keystore key (`ChatKeys.kt`, `ChatKeyStore.kt`) that isn't backed up. The master key never leaves the server.

- Format: `yy1:` + base64(12-byte nonce + AES-256-GCM ciphertext + 16-byte tag). Chat key: HKDF-SHA256 of the master key, no salt, info `yakyak/chat-text/1/{chatId}`, 32 bytes. `messageCrypto.ts`, `MessageCipher.swift` and `MessageCipher.kt` must match; all have tests with the same values. Anything without that form is plain text from before and is shown as it is.
- Apps encrypt before writing. If plain text arrives anyway, from an older version or a phone without the chat's key, `onMessageWritten` encrypts it within moments.
- Nothing is encrypted until `config/messageEncryption` says so. Versions without this feature show the encrypted text, so turn it on only when everyone has updated.

**Never delete or replace `MESSAGE_KEY`.** Without it, every encrypted message is lost.

```bash
# Once, before deploying the functions. Don't run it again.
openssl rand -base64 32 | tr -d '\n' | npx -y firebase-tools@latest functions:secrets:set MESSAGE_KEY --data-file=- --project circumvent-ktw

npm --prefix firebase/functions run build
node firebase/scripts/message-encryption.mjs status --project circumvent-ktw            # is it on, and how much is still plain
node firebase/scripts/message-encryption.mjs enable --project circumvent-ktw            # when everyone has updated
node firebase/scripts/message-encryption.mjs migrate --project circumvent-ktw --apply   # encrypt the messages already stored
node firebase/scripts/message-encryption.mjs reports --project circumvent-ktw           # read reports, with the reported messages
node firebase/scripts/message-encryption.mjs disable --project circumvent-ktw           # new messages are plain again; encrypted ones stay readable
```

## Shared lists

- Lists in Chat Info or the composer's + menu shows the chat's shared lists, such as groceries. Any member can make or delete a list and add, check off, uncheck and remove items; everyone sees changes live.
- Lists live in `chats/{chatId}/lists/{listId}` and their items in the `items` subcollection. Items show who checked them off. Changes made offline are sent later, except deleting a list, which needs a connection.
- The thread shows a line for each change, such as "Brenda added Milk to Groceries"; tapping it opens the list. The `onSharedListWritten` and `onSharedListItemWritten` functions post them. Changes one person makes to one list within five minutes of each other share a line ("Brenda updated Groceries"); creating and deleting a list always get their own.
- List changes don't send push notifications, count as unread or move the chat up the chat list. In a 1:1 chat where someone is blocked, lists are read-only.
- Android works the same (`SharedLists.kt`, `SharedListScreens.kt`, `SharedListRepository.kt`), with buttons instead of swipes for deleting a list and removing an item.

## GIFs

- GIF in the composer's + menu opens a picker with trending GIFs and search, from [KLIPY](https://docs.klipy.com). It needs a KLIPY app key in `KlipyAPIKey` in `ios/Circumvent/Info.plist`; while that is empty the menu item is hidden. Received GIFs play either way.
- A GIF is a `text` message that says "GIF" plus a `gif` map (`url`, `width`, `height`, `title`). App versions without GIF support show "GIF". GIF messages can be reacted to and deleted, not edited.
- KLIPY's rules: the search placeholder must be "Search KLIPY", results stay in the order returned, and GIFs load straight from KLIPY's URLs, never from a stored copy. No user id is sent. Searches use the strictest content filter.
- Android works the same and uses the same key: `android/app/build.gradle.kts` reads it from the iPhone's `Info.plist`. GIF files are only kept in memory (`GifFiles`).

## Polls (iOS)

- Poll in the composer's + menu asks for a question and 2-10 choices. Everyone in the chat has one vote, can change it or take it back, and sees results and who voted live.
- A poll is a `text` message whose text spells out the question and choices, plus a `poll` map (`question`, `options`). App versions without poll support show the text. Votes are in `votes` (uid -> index of the choice); the Firestore rules let people change only their own entry. Polls can be reacted to and deleted, not edited.

## Games

- Six games were renamed in what people see only. Their `kind`, collections, functions and the names in the code are still the old ones, because stored games and older apps use them: Daily Word is `wordGuess`, Word Rush `wordHunt`, Four of a Kind `links`, Mini Sudoku `sudokuMini`, Word Fuse `wordBomb` and Doodle Guess `quickDraw`.
- Games in the composer's + menu has the games under Live (everyone plays at the same time) and Daily. On iPhone, a new game needs a `category` in `GameMode` and a place in `GameMode.menu`, the list the menu shows.
- Games > Trivia in the composer's + menu offers Easy, Medium, Hard and Mixed. Tapping one starts a game of that level and puts its card in the chat. An easy, medium or hard game has 10 questions of that difficulty; a mixed one has 3 easy, then 4 medium, then 3 hard ones. Everyone in the chat (up to 16 people) can tap Play and answer the same 10 questions, whenever it suits them. After sending answers you see the right ones and everyone's scores so far, and the card shows who won when the game ends.
- A game ends when nobody is left who can still play, or after 24 hours (the `finishGames` function looks every 5 minutes). Everyone in the chat counts, also people whose app can't show games: with one of them in the chat, a game always runs the full 24 hours.
- The card is a `text` message with a `game` map (`id`, `kind`, `level`). The level is stored only there, and shows on the card, in the title of the game's screens and in the notification that a game started. Everywhere else it's only "Trivia". App versions from before games show its text, "Ann started Trivia. Update Yak Yak to play." It can be reacted to, replied to, pinned and deleted by whoever started it, not copied or edited. Deleting it closes the game for everyone.
- Only the functions `startGame`, `joinGame`, `submitGame` and `guessWord` write games, and `finishGames` ends them. `chats/{chatId}/games/{gameId}` says who has a place and who has played. The right answers and scores are in `results/current` under it, which the Firestore rules open to people who have played, and to the whole chat once the game has ended. Everyone's answers are in `gameSecrets`, for the server only.
- Games > Daily Word starts a game where everyone in the chat looks for the same word of five letters, in up to six guesses. Green is a letter in the correct spot, yellow one in another spot, gray one that isn't in the word. It has the same card, places, 24 hours and notifications as Trivia. The winners are those who found the word in the fewest guesses.
- A chat has one game of Daily Word a day, with one word for everyone. The day changes at midnight in Denver (`GAME_TIME_ZONE` in `games.ts`), wherever people are. `latest` in `wordGuessHistory/{chatId}` says which game that is. Starting another one the same day posts no card: `startGame` returns today's game with `already`, and the app opens it and says so. If today's card was deleted after someone tapped Play, the chat has to wait until tomorrow.
- The function `guessWord` judges each guess and keeps it in `gameSecrets`, so someone can leave and go on later, also on another phone. The word is only there and in `results/current`, which the rules close to everyone who isn't done. Others only ever see the colors of someone's guesses, never the guesses.
- The dictionary is `firebase/functions/src/wordGuessWords.ts`: `ANSWERS` has the words that can be the secret one, `OTHER_GUESSES` what can be guessed as well. `wordGuessHistory/{chatId}` has the words a chat has had, so it gets none twice until it has had them all. Daily Word needs nothing loaded, so the + menu always has it. Deploy the functions before an app version that has it.
- Games > Gem Blitz starts a game where everyone in the chat gets the same 8 by 8 board of gems and 20 moves. Three or more of a color clear for 20 points a gem, times two for what falls into place after that, then times three, and so on. Four in a line leave a gem that clears its row or column (the way the line went), an L or T a bomb (3 by 3), and five a color bomb, which clears the color it is swapped with. There is one game a day for each chat, as for Daily Word (`latest` in `gemBlitzHistory/{chatId}`), with the same card, places, 24 hours and notifications. The most points win.
- `joinGame` gives a Gem Blitz player only a seed. The board, the new gems and any reshuffle follow from it, the same for everyone. The app plays on its own, keeps the moves so far on the phone so leaving isn't a second try, and sends the 20 moves to `submitGame`, which plays them again and stores its own score. The rules are therefore written more than once, in `firebase/functions/src/gemBlitz.ts`, `ios/Circumvent/Models/GemGame.swift` and the Android app, and have to give exactly the same games. `firebase/tests/gemBlitz.json` (made by `firebase/scripts/make-gem-blitz-examples.mjs`) has whole games that the tests of both play. A change to the rules makes the games of apps that are already out invalid. Deploy the functions before an app version that has it.
- Games > Word Rush starts a game where everyone in the chat gets the same grid of 4 by 4 letters and 90 seconds to find words of three letters or more, going from tile to neighboring tile (also diagonally) and using each tile once. A Qu tile is two letters. Words of 3 to 7 letters give 100, 400, 800, 1,400 and 1,800 points, longer ones 2,200. There is one game a day for each chat (`latest` in `wordHuntHistory/{chatId}`), with the same card, places, 24 hours and notifications as the others. The most points win, and the results have everyone's longest word (`bestWords`). `newGrid` in `wordHunt.ts` only takes grids with at least 120 words, one of them with six letters or more.
- `joinGame` gives a Word Rush player the grid and how much time is left. The 90 seconds begin with the first call and run on while the app is closed. The app judges words itself, keeps them on the phone, and sends them to `submitGame` when the time is up, also if the game's screen was closed. If iOS ended the app before that, opening the game again sends them. That looks each one up again and counts its own score. Words are also taken after the 90 seconds, because a phone without a connection can only send them later.
- The dictionary of Word Rush is `firebase/functions/words/wordHunt.txt`, for the functions and the apps. `firebase/scripts/make-word-hunt-words.mjs` makes it from the public domain ENABLE word list, without words unfit for a family chat. `firebase/tests/wordHunt.json` (from `make-word-hunt-examples.mjs`) has grids with every word in them for the tests of both. An app that is already out keeps its list, so taking words out of the file can cost its players points. Deploy the functions before an app version that has Word Rush.
- Games > Four of a Kind starts a game (kind `links`) where everyone in the chat gets the same 16 words and sorts them into four groups of four, from yellow (easiest) to purple. Someone is done with the fourth group or the fourth mistake. There is one game a day for each chat (`latest` in `linksHistory/{chatId}`), with the same card, places, 24 hours and notifications as the others. The most groups win, then the fewest mistakes, then the shortest time, which runs from the first `joinGame` on, also while the app is closed.
- The server judges every try (`guessLinks`), so the app doesn't have the groups before its player is done. Trying the same four words again isn't a mistake. Others only get to see the colors of someone's tries (`patterns`), not the words. The card shows those colors for everyone once the game has ended. The app itself stops someone from trying the same four words twice, and starts its clock from the `seconds` in every reply.
- The puzzles are in `firebase/functions/src/linksPuzzles.ts`. Which one a chat gets follows from the date and the chat's id: it goes through the whole list before one comes again, and two chats rarely have the same on one day. Only one way of sorting a puzzle may be right. Add new ones at the end. Deploy the functions before an app version that has Four of a Kind, `onMessageCreated` first.
- Games > 2048 Sprint starts a game where everyone in the chat gets the same game of 2048 on 4 by 4 tiles, with the same new tiles in the same order, and plays until no move is left or 3 minutes are over. Merging two tiles gives as many points as the new tile shows. There is one game a day for each chat (`latest` in `sprint2048History/{chatId}`), with the same card, places, 24 hours and notifications as the others. The most points win, and the results have everyone's highest tile (`topTiles`).
- `joinGame` gives a 2048 Sprint player a seed and how much time is left. The 3 minutes begin with the first call and run on while the app is closed. As in Gem Blitz, the app plays on its own, keeps the moves on the phone, and sends them to `submitGame`, which plays them again. That happens when the time is up or no move is left, also if the game's screen was closed. If the app was ended before that, opening the game again sends them. The rules are in `firebase/functions/src/sprint2048.ts` and in each app, and have to give exactly the same games: `firebase/tests/sprint2048.json` (made by `firebase/scripts/make-sprint-2048-examples.mjs`) has whole games for the tests of all of them. A change to the rules makes the games of apps that are already out invalid. Deploy the functions before an app version that has it, `onMessageCreated` first.
- Games > Mini Sudoku starts a game (kind `sudokuMini`) where everyone in the chat gets the same Sudoku with 6 rows, 6 columns and boxes of 2 rows by 3 columns, for the digits 1 to 6. There is one game a day for each chat (`latest` in `sudokuMiniHistory/{chatId}`), with the same card, places, 24 hours and notifications as the others. The shortest time wins. Each wrong digit and each hint adds 10 seconds. `newSudoku` in `firebase/functions/src/sudokuMini.ts` only makes puzzles that can be solved step by step, without guessing.
- `joinGame` gives a Mini Sudoku player the puzzle and how long ago they started. The time begins with the first call, runs on while the app is closed, and ends when `submitGame` gets the full board and finds it right. The app works the solution out itself to mark wrong digits and give hints, so it sends how many of those there were (`mistakes`, `hints`), and the server adds the penalties. The board, with its notes, stays on the phone until the server has it. Deploy the functions before an app version that has it, `onMessageCreated` first.
- Games > Word Fuse starts a game (kind `wordBomb`) that everyone plays at the same time. A bomb goes around the circle with two to five letters, and whoever has it types a word with those letters in it before the fuse burns down. No word counts twice in a round. The first fuse is 15 seconds, each word makes the next one shorter (down to 7), and the letters get harder after 6 and 12 words. Everyone has 3 lives, and the last one left wins the round. Having the game open puts someone in the circle, so who comes during a round watches and is in the next one. A chat has one such game at a time: starting another gives the one that was used in the last 10 minutes, and otherwise ends the old one. There is no limit a day. It ends an hour after the last thing that happened in it, without a notification.
- How a game of Word Fuse stands is in `bomb` in its document in `games`, which the apps listen to. The rules let every member of the chat read it. The function `playWordBomb` changes it (`join`, `leave`, `start`, `word`, `boom`), with the rules in `firebase/functions/src/wordBomb.ts` and the dictionary of Word Rush. Nothing runs on the server while a fuse burns: the apps that show the game send `boom` a second after its end, and the server checks that with its own clock and counts it once. Someone who closed the game gets a fuse of 4 seconds. Every reply has the server's time, so an app can show the fuse right on a phone whose clock is off. Deploy the functions before an app version that has it, `onMessageCreated` first.
- Games > Doodle Guess starts a game (kind `quickDraw`) that people play live, together: one draws a secret word for 45 seconds, and the first of the others to guess it ends the round. A game has 10 rounds, or one for each player when there are more. A right guess brings 50 points, up to 50 more for speed, and 10 for each round won just before (up to 50); the drawer gets the points for speed too. A chat can have any number of games, one at a time. A game begins when the host taps Play, waits when only one is left, and ends an hour after its last round began. Only people who have it open get a turn to draw: whoever hasn't drawn yet, or whose turn was longest ago. So someone who comes in mid-round can guess at once and draws soon after.
- Everything after the start goes through `playQuickDraw` (`join`, `start`, `leave`, `guess` and `next`; see `firebase/functions/src/quickDrawGame.ts`). Nothing on the server watches the clock: the apps ask for `next` when the time is up, and the server decides. Everyone follows `live` in the game's document. The drawer's app writes the strokes to `strokes` itself, in pieces, so the others see the line grow; the rules only let the drawer do that, and only while they draw. What someone types in the guess box goes to `drafts/{uid}` (`round` and `text`) at most every 200 ms while someone else draws, and only the drawer can read it; the app deletes it when the box is empty, once a sent guess was judged, and when the round ends. Deploy the rules, `playQuickDraw`, `finishGames` and `deleteMyAccount` before an app version that shows it. The word is only in `gameSecrets` until the round is over.
- The words are in `firebase/functions/src/quickDrawWords.ts`, in packs. There is only the default one so far; `quickDrawHistory/{chatId}` has the words a chat has had, so none comes twice until all have been used. Deploy the rules and the functions before an app version that has Doodle Guess, `onMessageCreated` first.
- The live games (Doodle Guess and Word Fuse, also after Play Again) have a **lobby**: everyone who opens the game waits there until the host taps Play, which takes two people. The host is whoever started the game; while they are away it is the one who has been there longest, and they get it back when they return. The server decides that (`hostOf` in `firebase/functions/src/lobby.ts`) and keeps it in `live.lobby` or `bomb.host`. Apps say every 15 seconds that they are still there, and someone who was silent for 40 seconds no longer counts, so a phone that died can't hold up the game. In Word Fuse only the first round needs the host. Apps that have the button send `lobby: true`; if nobody's app does, the games start as they did before. Deploy `playQuickDraw`, `playWordBomb` and `deleteMyAccount` before an app version with it. On Android the shared part is `GameLobby.kt`, which also keeps the screen on for 10 minutes after the last person came or left, because a phone that turns its screen off leaves the lobby.
- Doodle Guess has a voice chat, which goes straight from phone to phone (WebRTC, at most 6 people, one connection for each pair) and is off until someone turns it on. The connections stay open for the whole game; microphones are on in the lobby, between rounds and at the final scores, and off while someone draws. In the game's document, `voice/{uid}` says who is in it, and `voiceSignals` has what two apps tell each other to connect; `firestore.rules` describes both, and `gameContract.json` has examples. The person with the smaller uid makes the offer, and offers again (`iceRestart`) when a pair isn't connected after 15 seconds. There are only STUN servers and no relay, so on some networks two people can't connect. The server deletes the signals when a game ends, and what is left of its voice chat when the chat's next one starts. Deploy the rules, `startGame`, `playQuickDraw`, `finishGames` and `deleteMyAccount` before an app version with it.
- On Android, `GameVoice` runs the voice chat while the game's screen shows, and `WebRtcVoicePhone` and `CallAudio` have the connections and the phone's sound (call mode, loudspeaker or headset, echo cancellation). The microphone permission is only asked for when someone turns voice chat on; that choice and the mute button are kept on the phone (`GameVoiceSettings`). Leaving the screen leaves the voice chat; turning the phone doesn't. WebRTC is the `io.github.webrtc-sdk:android` library, which adds about 12 MB for each kind of processor.
- On iPhone and iPad, the live games (Word Fuse and Doodle Guess) have sounds, with a button in the title bar that turns them off for both on that device. `GameTones.swift` works the sounds out as samples, so there are no sound files. `GameSounds` plays them as ambient audio, so they follow the silent switch and music goes on, and `LiveGameSounds` in the same file decides when. A new live game needs a function there, a modifier in `LiveGameSoundViews.swift`, and `GameSoundButton` in its title bar.
- On Android, the live games (Word Fuse and Doodle Guess) have sounds, with a button in the title bar that turns them off for both on that phone. `GameTones.kt` works the sounds out as samples, so there are no sound files. `GameSounds` plays them as game audio without asking for audio focus, so music goes on, and `LiveGameSounds.kt` decides when. A new live game needs a function there and `SoundToggle` in its title bar.
- **Play Again** is in the results of Trivia, Gem Blitz, Word Rush, 2048 Sprint, Word Fuse and Doodle Guess, not in those of the games played once a day (Daily Word, Four of a Kind and Mini Sudoku). It is `startGame` with `rematchOf`, the id of the game that is over. The first one to ask gets a new game, whose id is kept as `rematchGameId` in the old one, and everyone after that gets the same one, as long as they can still play it. In the live games the old game has to have ended; in the others it is enough that the caller is done. Gem Blitz, Word Rush and 2048 Sprint still have one game a day in the menu, and a rematch is an extra game that leaves that one as it was. A rematch counts for the limit of 10 games an hour that one person can start. Deploy `startGame` before an app version that has Play Again. On Android, `rematchKind` in `PlayAgain.kt` says which games have the button.
- `firebase/tests/gameContract.json` has examples of what the functions and the app exchange. The tests of both use it, so change it together with them.
- **Android** plays Trivia, Daily Word, Gem Blitz, Word Rush, Four of a Kind, 2048 Sprint, Mini Sudoku, Word Fuse and Doodle Guess (Games in the + menu) with the same functions and documents. The menu has them under Live (everyone plays at the same time) and Daily: `category` of `GameKind`, whose `all` is the list the menu shows; `GameMapperTest` reads the same contract file. As on iPhone, Trivia is in the menu only while `gameStatus/trivia` counts at least 10 questions of each difficulty, and unsent answers are lost when the game's screen is closed. The guesses of Daily Word are only on the server: opening a game again calls `joinGame` and goes on where it was left. When `startGame` says with `already` that the chat had its Daily Word today, that game opens with a line about it, as on iPhone. In Gem Blitz, `GemGame.kt` has the same rules as `gemBlitz.ts`, and `GemGameTest` plays the games in `gemBlitz.json`. The moves so far stay on the phone (`GemMoves`) until all 20 are sent, so closing the game halfway gives no second try. In Word Rush, `HuntGrid` has the rules of `wordHunt.ts`, and `WordHuntTest` looks for the words in `wordHunt.json`. `build.gradle.kts` puts the server's dictionary in the app as an asset. The words found stay on the phone (`HuntWords`) until they are sent. The time runs on when the game's screen closes, and the words are sent when it is up as long as the chat is open, otherwise when the game is opened again. Four of a Kind works like Daily Word: every four words go to `guessLinks`, and only the server has the groups. The app itself stops someone from trying the same four words twice, and `LinksTest` ranks the `winners` examples of the contract as the server does. In Word Fuse the app has none of the rules: `WordBombPlay` follows `bomb` in the game's document, joins and leaves with the screen, says when a fuse has burned down, and keeps the server's time (`ServerClock`). In 2048 Sprint, `SprintGame` has the same rules as `sprint2048.ts`, and `SprintGameTest` plays the games in `sprint2048.json`. The moves stay on the phone (`SprintMoves`) until they are sent, and the time runs on as in Word Rush.

This repo is public, so the questions aren't in it. Keep them in a file somewhere else, and load them with a script that checks the file first:

```json
{"questions": [
  {"id": "food-01", "topic": "food", "difficulty": "easy", "text": "…", "choices": ["…", "…", "…", "…"], "answer": 2}
]}
```

`answer` is the position of the right choice, counted from 0. `difficulty` is `easy`, `medium` or `hard`, and the script refuses a file with fewer than 10 questions of any of them. The topics are in the script.

```bash
node firebase/scripts/publish-trivia.mjs ~/questions.json --project circumvent-ktw            # shows what would change
node firebase/scripts/publish-trivia.mjs ~/questions.json --project circumvent-ktw --apply
```

Run it again after changing the file. The questions go in `triviaQuestions`, and `config/trivia` has a list of IDs for each difficulty (`easy`, `medium` and `hard`). `triviaHistory/{chatId}` has the same three lists, with what the chat has had: it gets no question twice until it has had all of that difficulty, and a game only adds to the lists it takes questions from. When too few questions are loaded for a level, starting it says that games aren't ready yet.

The script also stores how many questions of each difficulty there are in `gameStatus/trivia`, the only one of these documents that apps can read. The + menu has Trivia under Games only while there are at least 10 of each, so it appears by itself once the questions are loaded. If the questions were loaded before the script did this, run it once more with `--apply`.

The first time, deploy in this order:

1. The Firestore rules and indexes: `npx -y firebase-tools@latest deploy --only firestore`
2. Wait until the Firebase console shows both `games` indexes as enabled. Without them, deleting an account fails.
3. The functions: `npx -y firebase-tools@latest deploy --only functions`
4. The questions, with the script above.
5. The app.

## M3 behavior (iOS)

- Photo Library in the composer's + menu opens the system photo picker (up to 10 photos/videos at a time; no photo-library permission prompt is needed). Picks wait above the message box (`MediaOutbox.staged`, in memory only) until Send, so text can go with them. That text is a message of its own, written once its photos and videos are sent, as on Android. The menu also offers "Take Photo or Video", which opens the camera (clips up to 60 seconds, so they always fit the 50 MB cap).
- **Photos** are decoded with ImageIO (HEIC, JPEG, PNG, …), orientation-corrected, downscaled to 2048 px on the longest edge, and re-encoded as JPEG (quality steps down from 0.8 if needed). Metadata such as GPS location is not uploaded. A 480 px JPEG thumbnail is uploaded alongside.
- **Videos** are re-exported to H.264 MP4 at up to 720p (falling back to 540p if the 720p file is over the cap). A 480 px poster frame is uploaded as the thumbnail. Roughly a minute or two of video fits the 50 MB cap.
- Caps match the Storage rules: photos under 15 MB, videos under 50 MB. Over-cap media shows "This photo/video is too large to send …" with Discard.
- Storage layout: `chats/{chatId}/media/{senderUid}/{messageId}.jpg|.mp4`, plus `{messageId}_thumb.jpg`. The Firestore message ID is reserved up front, so the message and its objects share a key.
- Message documents add `mediaPath`, `thumbnailPath`, `contentType`, `width`, `height`, `durationSeconds` (video), and `sizeBytes`. The chat's `lastMessageText` becomes `Photo` or `Video`, and push notifications read "Sent a photo" / "Sent a video" (unchanged function text).
- While sending, an outgoing bubble shows the local preview with Preparing / Uploading NN% / Sending… If something fails (offline, permission, timeout after about 60 seconds without network), the bubble stays with the reason, **Retry**, and **Discard**. Leaving the thread does not cancel a send. Pending sends live in memory only and are cleared on sign-out or app termination.
- In the thread, photos render inline as thumbnails sized to their aspect ratio. Tap a photo to open a full-screen viewer (pinch to zoom, drag, double-tap to toggle zoom). Videos show the poster frame, a play button, and the duration. Tap one to play it full screen with AVKit. Long-press any media bubble for tapbacks, as with text.
- **iPhone and iPad, seeing the background**: with the chat at the newest message, swiping on pushes the messages up, all the way off the top (`ThreadLift.swift`). They stay there until a swipe down, a new message, a jump to a message or the keyboard brings them back; under 56 points they go back by themselves. Coming from older messages, the list still stops at the newest one. The space only exists while it is used, so opening a chat and scrolling to the bottom can't end in it.
- **iPhone and iPad save button**: photos and videos in a chat have a small button beside them (right of incoming ones, left of your own; on the photo's corner in Sticky Note or where there is no room) that saves the full-size file to Photos (`QuickSaveButton.swift`, `MediaQuickSaver`), with a spinner and then a checkmark. Voice messages, games and GIFs from the GIF picker don't have it.
- **Android** sends from its + menu (Photo Library, Take Photo, Take Video) with the same limits, Storage layout, fields and messages (`MediaOutbox`, `MediaProcessor`). Picks from Photo Library wait above the message box (`MediaOutbox.staged`, in memory only) until Send, so text can go with them. That text is a message of its own, written once its photos and videos are sent, so app versions and rules from before show it too. Videos are converted with Media3 Transformer. Photos and videos (up to 60 seconds) are taken with the phone's own camera app. The manifest has `CAMERA` for the video button, so Android also requires it here; `rememberCameraAccess` asks. They are kept in the cache (`CameraFiles`) until sent or discarded. Pictures pasted into the message box or inserted from the keyboard are copied there and sent as photos (`ComposerPaste.kt`), unless there is text to paste too.
- **Android video button**: the video camera button left of the microphone records up to 5 seconds with the front camera, never the rear one (`PhoneClipCamera`). It follows Live Mode like the microphone. On: hold to record, release to send, slide left to cancel. Off: tap to start, then Send or Cancel. Either way, at 5 seconds it stops and waits for Send or Cancel, even with the finger still down. Interrupted recordings and ones under half a second are discarded (`VideoClipRecorder`). Without microphone access the video has no sound. The clip then goes through `MediaOutbox` like a video from the camera app.
- **Android, seeing the background**: with the chat at the newest message, swiping on pushes the messages up, all the way off the top (`ThreadLift`). They stay there until a swipe down, a new message, a jump to a message or the keyboard brings them back. Coming from older messages, the list still stops at the newest one. The space isn't a row of the list, so opening a chat and scrolling to the bottom can't end in it.
- **Android save button**: photos and videos in a chat have a small button beside them (right of incoming ones, left of your own, on the photo's corner in Sticky Note) that saves the full-size file to the gallery (`QuickSaveButton.kt`, `MediaQuickSaver`), with a spinner and then a checkmark. Voice messages, GIFs and games don't have it.
- **Android Labs**: Settings > Labs has experiments to try out, saved on the phone (`Labs.kt`). Debug builds show it; in others, tapping the version at the bottom of Settings 7 times shows it for good. To add one, declare a `LabsFlag` with its choices and add it to `Labs.flags`; the row comes by itself. *Composer Mic & Video Layout* chooses between separate mic and video buttons (5 buttons, the default) and one button that opens into both above it (4 buttons, `RecordPicker`). With 4 buttons and Live Mode on: hold, slide up onto the mic or camera, release to send, slide left to cancel. Off: tap it, tap one, then Send or Cancel. A phone without a front camera or microphone keeps the separate button.

## Labs (iOS)

Settings > Labs has experiments to try out, saved on the device (`Labs.swift`). Debug and TestFlight builds show it (`TestBuild`, which asks StoreKit and falls back to the sandbox receipt). In App Store builds, tapping the version at the bottom of Settings 7 times shows it for good; until then every experiment uses its default. To add one, make an enum of its choices that conforms to `LabsFlag`, add it to `Labs.flags`, and read it with `@LabsStorage`.

- **Composer Mic & Video Layout**: 5 buttons (default) or 4 buttons, where one button opens into the microphone (left) and camera (right) above it (`RecordPicker`). In Live Mode: hold, slide onto one, release to send, slide left to cancel. Otherwise: tap it, tap one, then Send.

## Birthdays and events (iOS)

The gift button on the chat list shows all of them; Chat info shows one chat's. Each one is either private (`users/{uid}/events`) or shared with one chat (`chats/{chatId}/events`), where any member can change or delete it. New ones start as "Only me" unless added from Chat info. Birthdays have no year.

People can also add their own birthday and events in Settings > My Birthday & Events. These profile entries are in `users/{uid}/events` too, with a `sharedWith` list of the chats their owner turned on, one by one; it starts empty. The `onProfileEventWritten` function keeps a copy in each of those chats (`profileOwner` is set, and the rules let nobody change or delete it), so members never read the original or learn which other chats it's in. Only the owner can change an entry. Leaving a chat stops sharing with it. The copies have no `remindAt`: `sendEventReminders` sends one reminder per person for the original, however many of the chats they're in.

The app stores when the next reminder is due in `remindAt`. The `sendEventReminders` function runs every five minutes (Cloud Scheduler), pushes the due ones, and moves birthdays on to next year. People who muted the chat get no reminder. Whole days are reminded about at 9 AM in the time zone of whoever added them. The date rules are in both `FamilyEvent.swift` and `functions/src/events.ts`, with the same test cases.

**Android** has only the person's own birthday, in Settings > My Birthday (`MyBirthdayScreen`, `Birthday.kt`), with the same fields and sharing. It is chosen in a date picker, and only the month and day are saved. Other birthdays and events can't be seen or added there yet, but their reminders arrive.

## Alert sounds (iOS)

- Alert Sound in Settings sets the sound of new-message notifications; the same row under Mute in Chat info sets it for one chat. Choices are private, in `alertSoundSettings/{uid}`. `onMessageCreated` uses the recipient's sound for the sender in this chat, then for the sender in every chat, then for the chat, then their default, then the iPhone's, and sends the file name in `aps.sound`. Birthday and event reminders keep the iPhone's sound.
- iOS plays a push's sound from the app's `Library/Sounds`. `AlertSoundLibrary` keeps that folder the same as the server while the app is running. If a file isn't there yet, iOS plays its own sound.
- Tapping someone in the Members list of Chat info opens their profile (`PersonProfileView`), which sets the sounds for that person, for every chat (`personSounds`) or only this one (`chatPersonSounds`). There are two: `background` for notifications, and `foreground` while the app is open. When a push arrives in the open app, `InAppAlertSound` plays the foreground sound for `senderId` in the push, instead of the notification's sound. The open chat stays silent unless its sender has a foreground sound.
- The sounds everyone can pick are in `firebase/alertSounds`. To add, replace, rename or remove one, change the files and `catalog.json` there and run `node firebase/scripts/publish-alert-sounds.mjs --project circumvent-ktw --apply`. No new build is needed.
- People can record a sound or choose an audio file. It is converted to a `.caf` under 30 seconds and stored in `customAlertSounds/{uid}`, which only they can read. Deleting a sound clears every choice that used it, in the same write.

## Yak Yak Plus and tips (iOS)

Messaging is free. Yak Yak Plus, $0.99 a month, adds alert sounds, chat background photos, thread styles and writing formatted text. Reading formatted messages, seeing a chat's background or style, removing a background, and going back to the default style are free.

| Product | ID | Price |
| --- | --- | --- |
| Small Tip (consumable) | `com.ktw.circumvent.tip.small` | $0.99 |
| Big Tip (consumable) | `com.ktw.circumvent.tip.big` | $4.99 |
| Yak Yak Plus (monthly) | `com.ktw.circumvent.plus.monthly` | $0.99 |

- `PlusStore` decides who has Plus: a current subscription (bought or from an offer code), a complimentary unlock, or a debug or TestFlight build. Gate a new paid feature with `PlusStore.shared.hasPlus`, show `PlusLock`, and open `PaywallView`. Only the app enforces this; the Firebase rules don't know about subscriptions.
- When Plus ends, nothing on the server is deleted. The alert sound files leave the phone, so iOS plays its own sound, and they come back with Plus.
- Settings > Debug > Simulate Free tier shows the locks in debug and TestFlight builds. App Store installs don't have it and ignore a leftover value.
- Running from Xcode uses the prices in `Store/YakYak.storekit`. Keep it, `StoreProduct` and App Store Connect the same.
- Offer codes for Redeem Code are made in App Store Connect, on the subscription.

To give someone Plus for free, or take it back:

```bash
node firebase/scripts/complimentary-plus.mjs --project circumvent-ktw --phone +15555550100 --grant
node firebase/scripts/complimentary-plus.mjs --project circumvent-ktw --phone +15555550100 --revoke
node firebase/scripts/complimentary-plus.mjs --project circumvent-ktw --list
```

It needs `gcloud auth login` with access to the project. By hand in the Firebase console: in Firestore, make the document `complimentaryPlus/{uid}` with the boolean field `active` set to true, and delete it to take Plus back. Their uid is in `phoneNumbers/{their number}`. The rules let nobody write these documents from the app.

## On This Day (iOS)

The chat list shows photos sent in the user's chats on today's date in earlier years, and nothing when there are none. For each chat and earlier year since the chat was created, `OnThisDayPhotos` listens to that one day's messages (a `createdAt` range, so no composite index is needed). Only photos the server has confirmed are shown, so a photo deleted while the phone was offline never comes back. Photos from blocked people are left out.

## Apple Watch app (watchOS 10 or later)

- The target `WatchApp` (`com.ktw.circumvent.watchkitapp`) is embedded in the iPhone app and installs with it. `WatchWidget` in it is the complication and Smart Stack widget with the unread count. The version numbers of both must match the app's; `WatchPayloadTests` checks that.
- The watch never signs in and has no Firebase. It asks the iPhone over WatchConnectivity (`ios/Shared/WatchLink.swift`), and `WatchBridge` answers with the iPhone's own sign-in and message keys, also when iOS only woke the app in the background. While a chat is open on the watch, the iPhone listens to it, sends changes, and marks it read.
- The chat list and the last chats opened stay on the watch, so they can be read without the iPhone, until sign-out. A message written without the iPhone nearby waits and is sent later. The watch picks the message's ID, so one that arrives twice is sent once.
- Pushes go to the iPhone, and iOS passes them on to the watch. Reply and the three reactions on a message notification are handled by the iPhone app, wherever they are tapped, so they are on the iPhone's notifications too.
- Pushes with a badge set `content-available`, which wakes the iPhone app for a moment to pass the count on to the complication.

## Direct message notifications (iOS)

- Messages in 1:1 chats arrive as iOS communication notifications: the sender's profile photo (or colored initials) with a small app icon on it. Group messages and reminders look as before.
- `onMessageCreated` marks these pushes with `directMessage`, `senderPhotoURL` and `senderColor`, and sets `mutable-content` so iOS runs the target `NotificationExtension` (bundle ID `com.ktw.circumvent.notifications`) first. It downloads the photo for up to 8 seconds and falls back to the initials. Only photos in this project's storage are put in a push.
- The extension gives iOS the sender and chat ID, not the message text, as an `INSendMessageIntent`. Signing out deletes what iOS kept.
- The app needs the Communication Notifications capability. The extension's version numbers must match the app's; `DirectMessageNotificationTests` checks that.

## Share extension (iOS)

- Yak Yak is in the iPhone share sheet for photos, videos, links and text (target `ShareExtension`, bundle ID `com.ktw.circumvent.share`). You pick a chat, can add a message, and it is sent from the sheet; the app isn't opened. Up to 10 photos and 10 videos at a time, with the same resizing and size caps as in the app.
- The app and the extension share the sign-in through the keychain group `com.ktw.circumvent.shared` (`SharedSignIn.swift`). The first launch after updating moves an existing sign-in there, so the app has to be opened once before sharing works. There is no App Group.
- The extension compiles only a few of the app's files and writes messages itself in `ShareBackend.swift`. If the fields of text, photo or video messages change in `ChatRepository`, change them there too.
- `CURRENT_PROJECT_VERSION` and `MARKETING_VERSION` of the extension must match the app's. `ShareLogicTests` checks that.

## Privacy manifest (iOS)

`ios/Circumvent/PrivacyInfo.xcprivacy` declares the data Yak Yak collects and the Apple "required reason" APIs its own code uses (UserDefaults, `CA92.1`). Update it when a feature sends a new kind of data off the phone or uses another of those APIs, and keep the App Store privacy answers the same. Firebase and KraigKit ship their own manifests.

## Release notes (iOS)

Settings > What's New shows short, plain notes for users for every build, newest first. They come from `ios/Circumvent/ReleaseNotes.json`.

When you bump the build number, add an entry for the new build at the top of that file in the same commit, **before archiving**, with the version it ships as. Leave the versions on older entries alone.

Write `notes` for users: what they can do now, in a few short lines. Leave out "To test" steps and any mention of builds, older versions, or TestFlight. The build's TestFlight "What to Test" is a separate text: it covers the same changes and can add tester steps. `ReleaseNotesTests` fails if the current build has no entry or if an entry contains tester wording.

## Release notes (Android)

Settings > What's New on Android has its own list, in `android/app/src/main/java/com/ktw/circumvent/util/ReleaseNotes.kt`. It covers only Android builds, and Android build numbers are separate from the iPhone's.

For each build Kraig installs, in one commit:

1. Raise `versionCode` in `android/app/build.gradle.kts` by 1. Change `versionName` only for a new version.
2. Add a `ReleaseNote` at the top of the list with that build number, the version and the date. Leave older entries alone.

Write `notes` the same way as for the iPhone: what users can do now, in a few short lines, without tester steps or build numbers. `ReleaseNotesTest` fails if the current build has no entry or if an entry contains tester wording.

## Local build and test

### iOS (`ios/`)

Requires macOS, Xcode 15+, and an Apple development team matching `USSGBV55CM`.

```bash
# Open in Xcode
open ios/Circumvent.xcodeproj

# Resolve Swift packages, then build
xcodebuild -project ios/Circumvent.xcodeproj \
  -scheme Circumvent \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  -resolvePackageDependencies

xcodebuild -project ios/Circumvent.xcodeproj \
  -scheme Circumvent \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  build

# Unit tests
xcodebuild -project ios/Circumvent.xcodeproj \
  -scheme Circumvent \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  test
```

Phone auth on iOS needs the encoded app ID URL scheme (already in `Info.plist`), background remote notifications, and an APNs key uploaded to Firebase. The simulator falls back to reCAPTCHA.

### Android (`android/`)

Requires JDK 17+ and Android SDK 35.

```bash
cd android
./gradlew testDebugUnitTest assembleDebug
```

Add your debug/release SHA-1 and SHA-256 fingerprints to the Firebase Android app so Play Integrity / reCAPTCHA can verify the client.

Send Feedback calls the `feedbackToGithub` function, which only answers copies of the app that Firebase App Check knows:

- **Builds installed directly (debug):** each phone needs its debug token added once. Tap Send in Send Feedback, run `adb logcat -d | grep "debug secret"`, and add the token in Firebase console > App Check > Apps > the Android app > Manage debug tokens. Clearing the app's data or reinstalling makes a new one. Never commit or share a token.
- **Google Play builds (release):** use Play Integrity. The Play Integrity API is on for `circumvent-ktw`, the Android app is registered for it in App Check, and the Firebase Android app lists the SHA-256 fingerprints. Also link the project once in Play Console: Yak Yak > App integrity > Play Integrity API > Link Cloud project > `circumvent-ktw`.

### Firebase (`firebase/`)

Requires Node.js 22 and a local JDK for the Firestore/Storage emulators.

```bash
cd firebase/functions
npm install
npm run build
npm test

# Rules tests against the local emulators (Firestore + Storage).
# Storage rules read chat membership from Firestore, so run both emulators.
# A demo- project ID keeps everything offline. firebase-tools needs JDK 25+.
cd ..
npm install
npx -y firebase-tools@latest --project demo-circumvent \
  emulators:exec --only firestore,storage "npm run test:all-rules"

# Or individually
npx -y firebase-tools@latest --project demo-circumvent emulators:exec --only firestore "npm run test:rules"
npx -y firebase-tools@latest --project demo-circumvent emulators:exec --only firestore,storage "npm run test:storage-rules"

# Account deletion, with the real function against the emulators
npx -y firebase-tools@latest --project demo-circumvent \
  emulators:exec --only auth,functions,firestore,storage "npm run test:delete-account"

# Group invite functions and the phone number cleanup script
npx -y firebase-tools@latest --project demo-circumvent emulators:exec --only firestore "npm run test:group-invites"

# Join link functions
npx -y firebase-tools@latest --project demo-circumvent emulators:exec --only firestore "npm run test:join-links"

# Message encryption functions and script
npx -y firebase-tools@latest --project demo-circumvent emulators:exec --only firestore "npm run test:message-encryption"

# Birthday and event reminders
npx -y firebase-tools@latest --project demo-circumvent emulators:exec --only firestore "npm run test:event-reminders"

# Birthdays and events on profiles
npx -y firebase-tools@latest --project demo-circumvent emulators:exec --only firestore "npm run test:profile-events"

# Thread lines about shared lists
npx -y firebase-tools@latest --project demo-circumvent emulators:exec --only firestore "npm run test:shared-list-lines"

# Games
npx -y firebase-tools@latest --project demo-circumvent emulators:exec --only firestore "npm run test:games"

# The script that loads the Trivia questions
npx -y firebase-tools@latest --project demo-circumvent emulators:exec --only firestore "npm run test:publish-trivia"

# Start local emulators
npx -y firebase-tools@latest emulators:start
```

Deploy rules, indexes, and functions only after reviewing them:

```bash
cd firebase
npx -y firebase-tools@latest deploy --only firestore,storage,functions,hosting
```

Enable the Phone sign-in provider in Firebase Authentication, and add Auth test phone numbers before using live SMS.

## Deleting an account

Settings > Delete Account, on iPhone and Android, calls the `deleteMyAccount` Cloud Function, which deletes the profile, public card, phone lookup, push tokens, profile photo, alert sounds, complimentary Plus unlock, requests to join groups, private and profile birthdays and events (with their copies in chats), and sign-in account, and takes the person out of their groups. It also takes their place, score and answers out of every game, also in chats they had left, which can change who won. Every step can be repeated, so the app offers to try again after a failure. `deletedAccounts/{uid}` stays behind (uid and time only) so a device that is still signed in can't recreate the profile. Signing up again with the same number makes a new account. In 1:1 chats the uid stays and the phone number becomes "Deleted account". Messages and photos already sent, and birthdays and events added to a chat by hand, are kept.

## Security rules

Firestore and Storage rules are a deny-by-default v1 prototype. For M3 media, Storage only accepts writes into `chats/{chatId}/media/{yourUid}/{id}.jpg` (`image/jpeg`, non-empty, under 15 MB) or `.mp4` (`video/mp4`, non-empty, under 50 MB) from current chat members. Reads are members-only, and only the uploader may delete. Firestore requires a media message's `mediaPath` and `thumbnailPath` to point into the same chat and the sender's own folder with a type-matching extension, and validates the optional metadata fields. Beyond media: private profiles stay owner-only, phone lookup requires the exact E.164 document ID, chat members only can read/write chats and messages, sender checks apply on messages, and members may update only their own `typingAt`, `lastReadAt`, `mutedBy`, and `reactions` keys and their own `typing/{uid}` document. A group's creator may remove other members. Blocks live in `blocks/{uid}` (readable by that person) and `blockedBy/{uid}` (server only), written by the `setUserBlocked` function; while either person in a 1:1 chat has blocked the other, neither can send, edit or react there, and a blocked person can't invite the blocker to a group. Reports are saved by the `reportUser` function in the server-only `reports` collection, and people listed in `config/reports` (`{notifyUids: [uid]}`) get a push for each one; read them with `message-encryption.mjs reports`, because the message in them is encrypted. Any member may also set the chat's shared `threadStyle` (`bubbles`, `leftAligned`, `compact`, `notes`, or `stickyNote`), which applies to everyone in the chat, and set or remove its shared background image: `backgroundPath` on the chat, stored at `chats/{chatId}/background/{id}.jpg` (`image/jpeg`, under 15 MB, members only). A text message's bold, colors, lists and so on are in its optional `formatting` JSON string (up to 20,000 characters); `text` stays the plain words. The effect that plays with it (`confetti`, `spotlight`…; 14 in all) is in its optional `celebration` string, which the rules check against the list in `isValidCelebration`. Any member may pin a message for the whole chat and unpin any pin: `chats/{chatId}/pins/{messageId}` holds only who pinned it and when, and deleting a message deletes its pin. Reaction values are limited to one emoji each; 👍 ❤️ 😂 are stored as `thumbsUp` / `heart` / `laugh`. Media size caps remain 15 MB images / 50 MB video. Review and harden them before sharing the app beyond the family. I've set up prototype Security Rules to keep the data in Firestore safe. They are designed to be secure because members can only touch their own presence, mute, and reaction fields. However, you should review and verify them before broadly sharing your app. If you'd like, I can help you harden these rules.
