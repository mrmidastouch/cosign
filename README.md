# Cosign

Native iOS app and shared website for creator and brand work. Product decisions and implementation contracts are in [docs](docs/README.md). Read the decision ledger and relevant subsystem specifications before changing product behavior.

## Repository status

This repository is in the foundation phase. It has no connected Supabase project, production authentication, payments, or provider integrations. Screens and data flows must not imply those services are live.

## iOS

The Xcode project is generated from `ios/project.yml` with XcodeGen:

```sh
cd ios
xcodegen generate
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project Cosign.xcodeproj -scheme Cosign -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

The bundle identifier in the project is provisional. Signing and the release identifier require the Apple setup gate in the documentation.

## Web

The shared website starts in `web/`:

```sh
cd web
npm ci
npm run build
npm run dev
```

The current public page is a foundation preview. It does not offer signup or claim that campaigns, analytics, payments, or provider integrations are live. Authenticated routes will use the same Supabase project as iOS once that project is connected.
