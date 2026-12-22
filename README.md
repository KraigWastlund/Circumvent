# Circumvent

Circumvent v1 is a private family messaging app with native clients and a Firebase backend.

- **iOS:** SwiftUI (`ios/`), bundle ID `com.ktw.circumvent`, Apple Team ID `USSGBV55CM`
- **Android:** Kotlin + Jetpack Compose (`android/`), application ID `com.ktw.circumvent`
- **Backend:** Firebase project `circumvent-ktw` (`firebase/`)

v1 covers Phone SMS Auth, Firestore, Storage, FCM/APNs, Crashlytics, text/image/basic video messages, typing indicators, read receipts, and tapbacks 👍 ❤️ 😂.

This repository includes the M0 scaffold plus **M1**: phone auth, profiles, 1:1/group chats, and real-time text messaging. Builds and tests run locally. There is no GitHub Actions CI.

## Directory layout

```
.
├── README.md
├── ios/                      Native SwiftUI app + CircumventTests
│   ├── Circumvent.xcodeproj
│   └── Circumvent/           App sources, assets, GoogleService-Info.plist
├── android/                  Native Kotlin / Compose app + unit tests
│   ├── app/                  application module, google-services.json
│   └── gradle/               Version catalog + wrapper
└── firebase/                 Rules, indexes, emulators, Cloud Functions
    ├── firestore.rules
    ├── firestore.indexes.json
    ├── storage.rules
    ├── tests/                Firestore Security Rules tests
    └── functions/            TypeScript Cloud Functions v2
```

Firebase client config files are committed because this is a private repo and local builds need them:

- `ios/Circumvent/GoogleService-Info.plist`
- `android/app/google-services.json`

## M1 behavior

- Phone SMS sign-in with US `+1` default formatting and international `+` numbers. Firebase Auth test numbers work with the normal verification flow.
- First-time users create a display name and avatar color. Profiles live in `users/{uid}`, public name/color cards in `publicProfiles/{uid}`, and phone lookup in `phoneNumbers/{e164}`.
- Chat list is a real-time query of `chats` where `memberIds` contains the signed-in uid, ordered by `updatedAt`.
- 1:1 chats use deterministic IDs (`{smallerUid}_{largerUid}`) so both people share one thread.
- Group chats support a name, member list, add-by-phone, rename, and leave.
- Text messages write to `chats/{chatId}/messages/{messageId}` and update last-message metadata. Firestore offline persistence is enabled on both clients.

Photo upload, tapbacks, typing, and read receipts stay modeled for later milestones.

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

### Firebase (`firebase/`)

Requires Node.js 22 and a local JDK for the Firestore/Storage emulators.

```bash
cd firebase/functions
npm install
npm run build
npm test

# Rules tests against the Firestore emulator
cd ..
npm install
npx -y firebase-tools@latest emulators:exec --only firestore "npm run test:rules"

# Start local emulators
npx -y firebase-tools@latest emulators:start
```

Deploy rules, indexes, and functions only after reviewing them:

```bash
cd firebase
npx -y firebase-tools@latest deploy --only firestore,storage,functions
```

Enable the Phone sign-in provider in Firebase Authentication, and add Auth test phone numbers before using live SMS.

## Security rules

Firestore and Storage rules are a deny-by-default v1 prototype: private profiles stay owner-only, phone lookup requires the exact E.164 document ID, chat members only can read/write chats and messages, sender checks apply on messages, tapback/read-receipt updates are limited to the signed-in member, and media size caps remain 15 MB images / 50 MB video. Review and harden them before sharing the app beyond the family.
