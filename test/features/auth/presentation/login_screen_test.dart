import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:task_map_flow/app/app.dart';
import 'package:task_map_flow/core/errors/failure.dart';
import 'package:task_map_flow/core/result/result.dart';
import 'package:task_map_flow/features/auth/domain/models/auth_state.dart';
import 'package:task_map_flow/features/auth/domain/models/auth_user.dart';
import 'package:task_map_flow/features/auth/presentation/providers/auth_providers.dart';
import 'package:task_map_flow/features/workspaces/presentation/providers/workspace_providers.dart';
import '../../../helpers/fake_auth_repository.dart';
import '../../../helpers/fake_workspace_repository.dart';

void main() {
  late SharedPreferences prefs;
  late FakeAuthRepository fakeRepo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    fakeRepo = FakeAuthRepository(initialStatus: const AuthUnauthenticated());
  });

  Widget buildTestApp({Locale? locale}) {
    return ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authRepositoryProvider.overrideWithValue(fakeRepo),
        workspaceRepositoryProvider
            .overrideWithValue(FakeWorkspaceRepository()),
      ],
      child: TaskMapFlowApp(
        firebaseReady: true,
        locale: locale,
      ),
    );
  }

  group('LoginScreen Tests', () {
    testWidgets('renders all login elements', (tester) async {
      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('loginEmailField')), findsOneWidget);
      expect(find.byKey(const Key('loginPasswordField')), findsOneWidget);
      expect(find.byKey(const Key('signInSubmitButton')), findsOneWidget);
      expect(find.byKey(const Key('googleSignInButton')), findsOneWidget);
      expect(find.byKey(const Key('guestSignInButton')), findsOneWidget);
      expect(find.byKey(const Key('forgotPasswordButton')), findsOneWidget);
      expect(find.byKey(const Key('goToRegisterButton')), findsOneWidget);
      expect(find.text('TR'), findsOneWidget);
      expect(find.text('EN'), findsOneWidget);
    });

    testWidgets('validates empty email and password', (tester) async {
      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      final submitBtn = find.byKey(const Key('signInSubmitButton'));
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(find.text('Please enter your email'), findsOneWidget);
      expect(find.text('Please enter your password'), findsOneWidget);
      expect(fakeRepo.signInCallCount, 0);
    });

    testWidgets('validates invalid email format', (tester) async {
      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('loginEmailField')),
        'invalid-email',
      );
      await tester.enterText(
        find.byKey(const Key('loginPasswordField')),
        'password123',
      );
      final submitBtn = find.byKey(const Key('signInSubmitButton'));
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(find.text('Please enter a valid email address'), findsOneWidget);
      expect(fakeRepo.signInCallCount, 0);
    });

    testWidgets('successful sign-in submits email and password',
        (tester) async {
      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('loginEmailField')),
        'user@example.com',
      );
      await tester.enterText(
        find.byKey(const Key('loginPasswordField')),
        'securePassword123',
      );
      final submitBtn = find.byKey(const Key('signInSubmitButton'));
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(fakeRepo.signInCallCount, 1);
    });

    testWidgets('failed sign-in displays localized error message',
        (tester) async {
      fakeRepo.signInResult = const Err<AuthUser>(InvalidCredentialsFailure());

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('loginEmailField')),
        'user@example.com',
      );
      await tester.enterText(
        find.byKey(const Key('loginPasswordField')),
        'wrongpassword',
      );
      final submitBtn = find.byKey(const Key('signInSubmitButton'));
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(find.text('Incorrect email or password'), findsOneWidget);
    });

    testWidgets('guest sign in button signs in anonymously', (tester) async {
      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      final guestBtn = find.byKey(const Key('guestSignInButton'));
      await tester.ensureVisible(guestBtn);
      await tester.tap(guestBtn);
      await tester.pumpAndSettle();

      expect(fakeRepo.guestCallCount, 1);
    });

    testWidgets('language switcher updates locale between TR and EN',
        (tester) async {
      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      expect(find.text('Sign In'), findsWidgets);

      // Switch to TR
      await tester.tap(find.text('TR'));
      await tester.pumpAndSettle();

      expect(find.text('Giriş yap'), findsWidgets);

      // Switch back to EN
      await tester.tap(find.text('EN'));
      await tester.pumpAndSettle();

      expect(find.text('Sign In'), findsWidgets);
      expect(find.text('Continue with Google'), findsOneWidget);
    });

    testWidgets(
        'Google sign-in cancellation shows localized notice without crash',
        (tester) async {
      fakeRepo.googleSignInResult = const Err<AuthUser>(AuthCancelledFailure());

      await tester.pumpWidget(buildTestApp(locale: const Locale('en')));
      await tester.pumpAndSettle();

      final googleBtn = find.byKey(const Key('googleSignInButton'));
      await tester.ensureVisible(googleBtn);
      await tester.tap(googleBtn);
      await tester.pumpAndSettle();

      expect(fakeRepo.googleSignInCallCount, 1);
      expect(find.byKey(const Key('loginInfoBanner')), findsOneWidget);
      expect(find.text('Google sign-in was cancelled.'), findsOneWidget);
      expect(find.byKey(const Key('googleSignInButton')), findsOneWidget);
    });

    testWidgets('Google sign-in shows loading state and blocks double submit',
        (tester) async {
      final completer = Completer<Result<AuthUser>>();
      fakeRepo.googleSignInCompleter = completer;

      await tester.pumpWidget(buildTestApp(locale: const Locale('en')));
      await tester.pumpAndSettle();

      final googleBtn = find.byKey(const Key('googleSignInButton'));
      await tester.ensureVisible(googleBtn);
      await tester.tap(googleBtn);
      await tester.pump();

      // Second tap while loading must be ignored
      await tester.tap(googleBtn);
      await tester.pump();

      expect(fakeRepo.googleSignInCallCount, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      completer.complete(const Err<AuthUser>(AuthCancelledFailure()));
      await tester.pumpAndSettle();
    });

    testWidgets('Google provider conflict displays clear non-merging message',
        (tester) async {
      fakeRepo.googleSignInResult = const Err<AuthUser>(
        AccountExistsWithDifferentCredentialFailure(),
      );

      await tester.pumpWidget(buildTestApp(locale: const Locale('en')));
      await tester.pumpAndSettle();

      final googleBtn = find.byKey(const Key('googleSignInButton'));
      await tester.ensureVisible(googleBtn);
      await tester.tap(googleBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('loginErrorBanner')), findsOneWidget);
      expect(
        find.textContaining('Automatic account merging is disabled'),
        findsOneWidget,
      );
    });

    testWidgets('profile bootstrap failure stays on login and offers retry',
        (tester) async {
      fakeRepo.googleSignInResult =
          const Err<AuthUser>(ProfileBootstrapFailure());

      await tester.pumpWidget(buildTestApp(locale: const Locale('en')));
      await tester.pumpAndSettle();

      final googleBtn = find.byKey(const Key('googleSignInButton'));
      await tester.ensureVisible(googleBtn);
      await tester.tap(googleBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('loginErrorBanner')), findsOneWidget);
      expect(find.byKey(const Key('retryGoogleSignInButton')), findsOneWidget);
      expect(find.text('Home'), findsNothing);

      // Retry succeeds
      fakeRepo.googleSignInResult = const Success(AuthUser(
        id: 'google-retry-uid',
        email: 'retry@example.com',
        displayName: 'Retry User',
        isAnonymous: false,
        isEmailVerified: true,
      ));
      await tester.ensureVisible(
        find.byKey(const Key('retryGoogleSignInButton')),
      );
      await tester.tap(find.byKey(const Key('retryGoogleSignInButton')));
      await tester.pumpAndSettle();

      expect(fakeRepo.googleSignInCallCount, 2);
      expect(find.text('Home'), findsOneWidget);
    });
  });
}
