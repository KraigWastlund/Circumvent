# Circumvent

Circumvent v1 is a private family messaging app with native clients and a Firebase backend.

- **iOS:** SwiftUI (`ios/`), bundle ID `com.ktw.circumvent`, Apple Team ID `USSGBV55CM`
- **Android:** Kotlin + Jetpack Compose (`android/`), application ID `com.ktw.circumvent`
- **Backend:** Firebase project `circumvent-ktw` (`firebase/`)

v1 covers Phone SMS Auth, Firestore, Storage, FCM/APNs, Crashlytics, text/image/basic video messages, typing indicators, read receipts, and tapbacks 👍 ❤️ 😂.

This repository is the M0 scaffold: project layout, Firebase config, security rules, Cloud Functions skeleton, native app shells, domain models, and unit tests. Builds and tests run locally. There is no GitHub Actions CI.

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
    └── functions/            TypeScript Cloud Functions v2
```

Firebase client config files are committed because this is a private repo and local builds need them:

- `ios/Circumvent/GoogleService-Info.plist`
- `android/app/google-services.json`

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

### Android (`android/`)

Requires JDK 17+ and Android SDK 35.

```bash
cd android
./gradlew testDebugUnitTest
./gradlew assembleDebug
```

### Firebase (`firebase/`)

Requires Node.js 22 and a local JDK for the Firestore/Storage emulators.

```bash
cd firebase/functions
npm install
npm run build
npm test

# From firebase/, start local emulators
cd ..
npx -y firebase-tools@latest emulators:start
```

Deploy rules, indexes, and functions only after reviewing them:

```bash
cd firebase
npx -y firebase-tools@latest deploy --only firestore,storage,functions
```

## Security rules

Firestore and Storage rules in this scaffold are a deny-by-default v1 prototype: chat members only, sender checks on messages, tapback/read-receipt updates for members, and media size caps (15 MB images, 50 MB video). Review and harden them before sharing the app beyond the family.
