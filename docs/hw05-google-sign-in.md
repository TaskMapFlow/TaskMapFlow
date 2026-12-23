# HW05 – Google Sign-In Integration (TaskMapFlow)

## 1. Why Google Sign-In?

TaskMapFlow targets university students and professionals who already rely on Google accounts across academic and team collaboration tools, making Google Sign-In the lowest-friction federated identity option. Integrating the official `google_sign_in` SDK with Firebase Authentication delegates OAuth 2.0 / OpenID Connect token verification to Firebase's trusted backend while keeping the existing Spark plan, Clean Architecture boundaries, and `users/{uid}` Firestore data model intact. This removes password fatigue without introducing custom OAuth infrastructure, Cloud Functions, or server secrets in the mobile client.

## 2. User Stories (HW03 Roles)

1. **As a User / Team Member**, I want to sign in to TaskMapFlow with my Google account so that I can create my workspace profile in seconds without creating and remembering a separate password.
2. **As a User / Team Member**, I want my existing profile edits (display name, bio, GitHub URL) and workspaces to remain intact across sign-out and sign-in sessions, while keeping my data strictly isolated from any other Google account used on the same device.
3. **As a Project Leader / Team Lead**, I want a reliable and cancel-safe Google Sign-In flow backed by a consistent Firebase UID so that my owned workspaces, team memberships, and sprint assignments stay anchored to one stable account identity.
4. **As a Project Leader / Team Lead**, I want provider conflicts (when an email is already registered via another sign-in method) to be rejected cleanly without automatic account merging so that team project data cannot be accidentally overwritten or hijacked.

## 3. Authentication & Data Flow Architecture

```mermaid
sequenceDiagram
    participant UI as Flutter UI (LoginScreen / Router)
    participant Ctrl as Riverpod AuthController
    participant Repo as FirebaseAuthRepository (Data)
    participant GSDK as Official Google Sign-In SDK
    participant FAuth as Firebase Authentication (Backend)
    participant FS as Cloud Firestore (users/{uid} & data)

    UI->>Ctrl: Tap "Continue with Google" (double-submit guarded)
    Ctrl->>Repo: signInWithGoogle()
    Repo->>GSDK: GoogleSignIn(scopes: ['email', 'profile']).signIn()
    alt User cancels Google sheet
        GSDK-->>Repo: null / sign_in_canceled
        Repo-->>Ctrl: Err(AuthCancelledFailure)
        Ctrl-->>UI: Normal state + localized cancel notice (stay on /login)
    else Google account selected
        GSDK-->>Repo: GoogleSignInAuthentication (idToken, accessToken)
        Repo->>FAuth: signInWithCredential(GoogleAuthProvider.credential)
        Note over FAuth: Verifies Google OIDC ID token signature,<br/>audience, expiry, and issues Firebase UID
        alt Provider conflict (account-exists-with-different-credential)
            FAuth-->>Repo: FirebaseAuthException
            Repo-->>Ctrl: Err(AccountExistsWithDifferentCredentialFailure)
            Ctrl-->>UI: Clear message: no auto-merge; sign in with existing method
        else Firebase Auth succeeds
            FAuth-->>Repo: UserCredential (firebaseUid)
            Repo->>FS: Transaction ensureProfileExists(users/{uid})
            alt First login (doc missing)
                FS-->>Repo: Create users/{uid} (valid schema, empty bio/githubUrl)
            else Repeat login (doc exists)
                FS-->>Repo: Return existing users/{uid} untouched (no overwrite)
            end
            alt Profile bootstrap fails
                Repo->>FAuth: signOut() rollback (no fake success)
                Repo-->>Ctrl: Err(ProfileBootstrapFailure)
                Ctrl-->>UI: Error banner + Retry action (stay on /login)
            else Profile ready
                Repo-->>UI: Emit AuthAuthenticated(AuthUser) -> GoRouter /home
                UI->>FS: Watch uid-scoped streams (users/{uid}, workspaces, tasks)
            end
        end
    end
```

### Layer Responsibilities
- **Flutter UI & Riverpod (`lib/features/auth/presentation/`, `lib/app/router.dart`)**: Renders the Google-branded button, prevents double submission, maps domain `Failure` subtypes to localized TR/EN strings, protects routes via `GoRouter`, and invalidates all user-scoped providers on sign-out or UID switch.
- **Official Google Sign-In SDK (`google_sign_in` in `lib/features/auth/data/`)**: Presents Google's native iOS authentication sheet with minimal scopes (`email`, `profile`), returns OIDC credentials, and clears local SDK state via `signOut()` on logout (without calling `disconnect()`).
- **Firebase Authentication (`firebase_auth` in `lib/features/auth/data/`)**: Performs trusted backend verification of the Google ID token, enforces provider conflict policy, and issues the canonical `uid` and Firebase ID token for Firestore Security Rules.
- **Cloud Firestore (`cloud_firestore` in `lib/features/profile/data/`, `firestore.rules`)**: Stores `users/{uid}` and all user workspaces/tasks keyed by Firebase UID under existing owner/member security rules (`request.auth.uid == userId`); no rules were loosened for Google Sign-In.

## 4. SDKs, Token Verification & Firebase UID Continuity

- **Packages Used**: `firebase_core: ^3.8.1`, `firebase_auth: ^5.7.0`, `cloud_firestore: ^5.6.12`, and `google_sign_in: ^6.2.1` (resolved `6.3.0` / `google_sign_in_ios 5.9.0`).
- **Where Token Verification Happens**: The Flutter client never implements custom OAuth/JWT verification and holds no server client secret or Admin SDK key. `FirebaseAuth.signInWithCredential(GoogleAuthProvider.credential(...))` transmits the Google OIDC `idToken` to Firebase Authentication's backend, which cryptographically verifies the token against Google's signing keys and audience (`CLIENT_ID` for project `taskmapflow`).
- **Account Continuity via Firebase UID**: All application data (`users/{uid}`, `workspaces.ownerId`, `map_nodes.ownerId`, `map_connections.ownerId`, and subcollections) is anchored strictly to `request.auth.uid`, never matched by display name or email string.
- **Idempotent First-Login Profile Bootstrap**: `FirebaseProfileRepository.ensureProfileExists` runs a Firestore transaction on `users/{uid}`. If absent, it creates the document strictly matching `isValidProfile` (`id`, `displayName`, `bio`, `githubUrl`, `createdAt`, `updatedAt`). If present, it returns the existing profile untouched so user edits are never overwritten by Google metadata.
- **Guest Account Scope**: Guest sessions continue to use the existing email/password `linkWithCredential` flow (`LinkAccountScreen`). Guest-to-Google account upgrade is intentionally excluded from HW05, and no Google upgrade action is shown in the guest UI.

## 5. Key Code References (No Tokens or Secrets)

- **Domain failures & repository contracts**:
  - `lib/core/errors/failure.dart` (`AuthCancelledFailure`, `AccountExistsWithDifferentCredentialFailure`, `ProfileBootstrapFailure`, `AuthProviderUnavailableFailure`)
  - `lib/features/auth/domain/repositories/auth_repository.dart` (`signInWithGoogle()`)
  - `lib/features/profile/domain/repositories/profile_repository.dart` (`ensureProfileExists(...)`)
- **Data layer (Google SDK + Firebase Auth + Firestore bootstrap)**:
  - `lib/features/auth/data/repositories/firebase_auth_repository.dart` (`GoogleSignIn(scopes: const ['email', 'profile'])`, `signInWithGoogle()`, `signOut()` clearing Google SDK state without `disconnect()`, and auth stream gating during profile bootstrap)
  - `lib/features/profile/data/repositories/firebase_profile_repository.dart` (`ensureProfileExists` Firestore transaction + `sanitizeInitialDisplayName`)
- **Presentation, Localization & Session Isolation**:
  - `lib/features/auth/presentation/providers/auth_providers.dart` (`AuthController.signInWithGoogle()`, `mapAuthFailureToMessage`)
  - `lib/features/auth/presentation/widgets/auth_form_components.dart` (`GoogleSignInButton`)
  - `lib/features/auth/presentation/screens/login_screen.dart` (Google button, loading/double-submit guard, localized cancel info banner, profile-bootstrap retry banner)
  - `lib/app/router.dart` (`RouterNotifier._invalidateUserScopedProviders()`, UID-keyed `_AppShell`, unauthenticated route guard)
  - `lib/features/team/presentation/providers/team_providers.dart` & `lib/features/workspaces/presentation/providers/map_connection_providers.dart` (`.autoDispose` + `currentUserIdProvider` scoping)
  - `ios/Runner/Info.plist` (`GIDClientID` and `CFBundleURLTypes` URL scheme matching `GoogleService-Info.plist`; `GoogleService-Info.plist` remains excluded via `.gitignore`)

## 6. HW05 Verification Matrix (T1–T5)

> Automated unit/widget tests verify controller state, UI behavior, router guards, and provider isolation with fakes (`flutter test test/features/auth/` — 53/53 passed; `flutter analyze --fatal-infos` — 0 issues), and are **not** counted as real Google Sign-In verification. The iOS CocoaPods installation (`AppAuth`, `GTMAppAuth`, `GoogleSignIn 8.0.0`, `GTMSessionFetcher 3.5.0`) succeeded with full TLS verification enabled after forwarding the agent shell's `CURL_CA_BUNDLE` to CocoaPods/Typhoeus (`libcurl` `:cainfo`). T1–T5 below require live execution with two real Google accounts against Firebase project `taskmapflow`.

| Test | Scenario & Steps | Expected Result | Actual Result | Screenshot Status |
|---|---|---|---|---|
| **T1** | **First-time Google Sign-In**: Launch app unauthenticated → tap **Continue with Google** → complete Google sign-in with Account A (new to TaskMapFlow) → open **Profile** tab and verify `users/{uidA}` in Firestore Console. | Redirects to `/home`; `users/{uidA}` document created with valid schema; Account A's display name appears in Profile. | **Manuel doğrulama bekliyor** (live Google account + Firebase Console check required) | Bekliyor (`T1-first-login.png`) |
| **T2** | **Repeat Sign-In & Data Persistence**: As Account A, edit Profile (custom display name, bio, GitHub URL) and create a workspace → **Sign Out** → sign back in with Account A via Google. | Same Firebase UID (`uidA`); custom display name, bio, GitHub URL, and workspace are preserved (not overwritten by Google profile data). | **Manuel doğrulama bekliyor** | Bekliyor (`T2-repeat-login.png`) |
| **T3** | **Google Sign-In Cancellation**: From `/login`, tap **Continue with Google** → dismiss/cancel Google's native sheet. | App stays on `/login`, shows localized cancellation notice ("Google sign-in was cancelled." / "Google ile giriş iptal edildi."), no crash, buttons re-enabled. | **Manuel doğrulama bekliyor** (UI/controller cancel path also covered by automated tests) | Bekliyor (`T3-cancel.png`) |
| **T4** | **Protected Routes Blocked After Sign-Out**: Sign in → navigate to `/profile` or a workspace → **Sign Out** → attempt back navigation or reopening protected views. | Redirected immediately to `/login`; protected routes (`/home`, `/profile`, `/manage`, `/workspace/:id`) cannot be accessed without re-authenticating. | **Manuel doğrulama bekliyor** (router guard also covered by automated tests) | Bekliyor (`T4-signout-guard.png`) |
| **T5** | **Two Distinct Google Accounts & Data Isolation**: After signing out Account A, tap **Continue with Google** → choose **Account B** → inspect **Home** and **Profile** tabs and verify `users/{uidB}` in Firestore. | Account picker allows choosing Account B; distinct Firebase UID (`uidB != uidA`); Account B sees only its own profile/workspaces and never flashes Account A's data. | **Manuel doğrulama bekliyor** (provider invalidation & isolation also covered by automated tests) | Bekliyor (`T5-account-isolation.png`) |

## 7. Demo Video Shot List (2–4 Minutes)

1. **0:00–0:20 — Intro (Team Endura & TaskMapFlow)**: Open with the **Team Endura** team name and **TaskMapFlow** app title clearly visible, then show the Login screen (existing email/password + guest options alongside the new **Continue with Google** button).
2. **0:20–1:05 — T1 (First-Time Google Sign-In & Profile Bootstrap)**: Tap **Continue with Google**, sign in with Account A (new to TaskMapFlow), show automatic redirect to Home, open Profile tab showing Account A's display name, and briefly show `users/{uidA}` created in Firebase Console.
3. **1:05–1:50 — T2 (Repeat Sign-In & Data Persistence)**: Edit Account A's profile (custom display name, bio, GitHub URL) and create a test workspace, sign out from Profile, sign back in with Account A via Google, and verify the same Firebase UID and preserved edits/workspace.
4. **1:50–2:15 — T3 (Google Sign-In Cancellation)**: Sign out to return to `/login`, tap **Continue with Google**, dismiss/cancel Google's native sheet, and show the short localized cancellation notice on a stable, responsive Login screen with no crash.
5. **2:15–2:45 — T4 (Post-Logout Route Protection)**: Sign in (or from an active session navigate to Profile/workspace), tap **Sign Out**, confirm immediate redirect to `/login`, and demonstrate that back navigation or attempting to access protected views stays blocked on `/login`.
6. **2:45–3:35 — T5 (Second Google Account & Data Isolation)**: Tap **Continue with Google**, select Account B from the Google account picker, show Account B's separate profile and isolated workspaces (zero data from Account A), and confirm two distinct UIDs (`uidA != uidB`) in Firebase Console.

## 8. Out of Scope / Release Readiness Note

This HW05 milestone is **not** App Store release-ready. Sign in with Apple (required by Apple App Store Review Guidelines whenever third-party login is offered), in-app account deletion, Firebase App Check enforcement, and final App Store review compliance remain tracked as open items in `docs/release-checklist.md`.
