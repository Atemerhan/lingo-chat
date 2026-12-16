# LingoChat — End-to-End Encrypted Auto-Translating iOS Chat

[![iOS CI](https://github.com/Atemerhan/lingo-chat/actions/workflows/ios.yml/badge.svg)](https://github.com/Atemerhan/lingo-chat/actions/workflows/ios.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-10b981.svg)](./LICENSE)
[![iOS 18+](https://img.shields.io/badge/iOS-18.0%2B-000000.svg?logo=apple)](https://developer.apple.com/ios/)
[![Swift 5 / SwiftUI](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20CryptoKit-F05138.svg?logo=swift)](https://developer.apple.com/swift/)
[![Supabase](https://img.shields.io/badge/Backend-Supabase%20Realtime%20%2B%20RLS-3ECF8E.svg?logo=supabase)](./supabase/README.md)

**[简体中文](./README.md) · [English](./README_EN.md) · [Supabase Guide (CN)](./supabase/README.md) · [Privacy Policy](./docs/privacy-policy.md) · [Contributing (CN)](./CONTRIBUTING.md)**

1-on-1 end-to-end encrypted, receiver-side auto-translating chat app for **iOS 18+**. Each participant picks their own preferred language; incoming messages arrive as ciphertext, decrypt locally on **your own iPhone**, and translate into your language on-device first—with long-press to inspect the original text at any time.

---

## Key Capabilities

- **True Receiver-Side Translation**: Senders transmit only encrypted original text (`X25519` key agreement + `HKDF-SHA256` + `ChaChaPoly`, private keys isolated in iOS Keychain). Changing your preferred language re-translates visible chat history locally without asking the sender to resend.
- **On-Device First, Cloud Fallback with Strict Opt-Out**:
  - Uses Apple's programmable **Translation** framework (`iOS 18+` `LanguageAvailability` + `TranslationSession`, with in-app offline language-pack preparation).
  - Falls back to the authenticated Supabase Edge Function (`supabase/functions/translate`, rate-limited per JWT user `sub` at 30/min & 300/day with optional Upstash Redis) for unsupported offline pairs such as **Kazakh (`kk`)**.
  - Disabling **Allow cloud translation** (`allowCloudTranslation` in `UserDefaults`) guarantees zero plaintext ever leaves the device; unsupported pairs gracefully display the original text with an offline-unavailable badge.
- **6 Built-In Localizations (Including RTL)**: Simplified Chinese (`zh-Hans`), English (`en`), Russian (`ru`), Kazakh (`kk`), Arabic (`ar`, automatic right-to-left bubble & UI layout), and Spanish (`es`).
- **Bounded Encrypted Local Cache**: SwiftData translation cache keyed by `(messageId, targetLanguage)` with in-flight request deduplication, 60-day TTL & 8 MB LRU eviction, `completeUntilFirstUserAuthentication` file protection, and automatic wipe on sign-out or account deletion.
- **Safety & App Store Guideline 1.2 Compliance**: First-launch EULA/Privacy consent gate (`LegalConsentGate`), optional decrypted-evidence message reporting, bidirectional RLS blocklist (`is_blocked_between`), local objectionable-content filter, and one-tap permanent account deletion (`delete_my_account()` RPC + 30-day server ciphertext retention via `pg_cron`).

---

## Architecture

```text
Sender iPhone                         Supabase                         Receiver iPhone
─────────────                         ────────                         ───────────────
Plaintext ──CryptoKit E2EE──▶ messages table (ciphertext only) ──Realtime──▶ Decrypt (Keychain X25519)
                                                                                   │
                                                                                   ▼
                                                                      MessageTranslator (Core/Translation)
                                                                        1. SwiftData cache hit? → return
                                                                        2. NaturalLanguage source detection
                                                                        3. TranslationRouter engine selection
                                                                           ├─ Apple Translation (on-device / offline)
                                                                           └─ CloudTranslator ──HTTPS──▶ Edge Function `translate`
                                                                        4. Persist to bounded SwiftData cache
```

## Project Layout

```text
project.yml                 XcodeGen specification (no tracked .xcodeproj)
Config/                     App.xcconfig & Secrets.example.xcconfig (Secrets.xcconfig gitignored)
App/                        LingoChatApp, AppEnvironment DI container, RootView, Onboarding, SignInView
Features/Chat/              ConversationListView, ChatView, ChatViewModel, MessageBubbleView, ReportSheetView
Features/Settings/          SettingsView, OfflineLanguagePacksView, TranslationPlaygroundView (DEBUG)
Core/Translation/           Router, Coordinator, OnDeviceTranslator, CloudTranslator, SwiftData cache & eviction
Core/Crypto/                X25519 + HKDF-SHA256 + ChaChaPoly E2EE & KeychainPrivateKeyStore
Core/Backend/               Supabase Auth (Sign in with Apple), PostgREST & Realtime client
Core/Moderation/            ModerationCoordinator, LegalConsentGate, BlockedUsersView & content filter
Resources/                  6-language Localizable.strings (91 keys each) & Asset catalog
Tests/LingoChatTests/       XCTest unit suite (Router, Coordinator, Cache/Eviction, E2EE, Moderation, Chat UI)
Tests/translate-function/   Node.js TypeScript unit tests for Edge Function per-user rate limiting
supabase/                   SQL migrations (schema, RLS, delete_my_account, pg_cron retention) & Edge Function
docs/                       Bilingual Privacy Policy, EULA, and App Store review & nutrition templates
```

---

## Quick Start

### 1. Generate & Run in Xcode (macOS + Xcode 16 / 26+)

```bash
brew install xcodegen
cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig   # Optional: add SUPABASE_URL, SUPABASE_ANON_KEY, Team ID
xcodegen generate
open LingoChat.xcodeproj
```

> Without a configured Supabase project, `DEBUG` builds provide **"Skip sign-in (debug)"** and the **Translation Playground** so you can test the UI and translation pipeline locally. Note that Apple's on-device `Translation` framework requires a physical iPhone running iOS 18+ for live offline translation.

### 2. Run Automated Tests

```bash
# iOS Simulator XCTest suite
xcodebuild test -project LingoChat.xcodeproj -scheme LingoChat \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO

# Supabase Edge Function rate-limiter tests (Node.js 22.6+ / 24+)
node --test Tests/translate-function/rateLimit.test.ts
```

Every push and pull request automatically builds and runs the simulator XCTest suite on macOS via [`.github/workflows/ios.yml`](./.github/workflows/ios.yml).

---

## License

Released under the [MIT License](./LICENSE).
