import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:task_map_flow/core/errors/failure.dart';
import 'package:task_map_flow/core/result/result.dart';
import 'package:task_map_flow/features/auth/data/repositories/firebase_auth_repository.dart';
import 'package:task_map_flow/features/auth/domain/models/auth_user.dart';
import 'package:task_map_flow/features/auth/presentation/providers/auth_providers.dart';
import 'package:task_map_flow/features/profile/data/repositories/firebase_profile_repository.dart';
import 'package:task_map_flow/features/profile/domain/models/user_profile.dart';
import '../../../helpers/fake_auth_repository.dart';
import '../../../helpers/fake_profile_repository.dart';

void main() {
  group('AuthController Tests', () {
    late FakeAuthRepository fakeRepo;
    late ProviderContainer container;

    setUp(() {
      fakeRepo = FakeAuthRepository();
      container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
    });

    tearDown(() {
      container.dispose();
    });

    test('initial state is data(null)', () {
      final state = container.read(authControllerProvider);
      expect(state, const AsyncValue<void>.data(null));
    });

    test('signInWithEmailAndPassword success transitions state to data(null)',
        () async {
      final controller = container.read(authControllerProvider.notifier);

      final result = await controller.signInWithEmailAndPassword(
        email: 'test@example.com',
        password: 'password123',
      );

      expect(result.isSuccess, isTrue);
      expect(fakeRepo.signInCallCount, 1);
      expect(
        container.read(authControllerProvider),
        const AsyncValue<void>.data(null),
      );
    });

    test('signInWithEmailAndPassword failure sets error state', () async {
      fakeRepo.signInResult = const Err<AuthUser>(InvalidCredentialsFailure());
      final controller = container.read(authControllerProvider.notifier);

      final result = await controller.signInWithEmailAndPassword(
        email: 'test@example.com',
        password: 'wrongpassword',
      );

      expect(result.isError, isTrue);
      expect(container.read(authControllerProvider).hasError, isTrue);
    });

    test('signUpWithEmailAndPassword success and error handling', () async {
      final controller = container.read(authControllerProvider.notifier);

      final res1 = await controller.signUpWithEmailAndPassword(
        name: 'Jane',
        surname: 'Doe',
        email: 'jane@example.com',
        password: 'secretpassword',
      );

      expect(res1.isSuccess, isTrue);
      expect(fakeRepo.signUpCallCount, 1);

      fakeRepo.signUpResult = const Err<AuthUser>(EmailAlreadyInUseFailure());
      final res2 = await controller.signUpWithEmailAndPassword(
        name: 'Jane',
        surname: 'Doe',
        email: 'jane@example.com',
        password: 'secretpassword',
      );

      expect(res2.isError, isTrue);
      expect(container.read(authControllerProvider).hasError, isTrue);
    });

    test('signInAnonymously sets guest session', () async {
      final controller = container.read(authControllerProvider.notifier);

      final result = await controller.signInAnonymously();

      expect(result.isSuccess, isTrue);
      expect(fakeRepo.guestCallCount, 1);
    });

    test('linkGuestWithEmailAndPassword preserves UID on success', () async {
      final controller = container.read(authControllerProvider.notifier);

      final result = await controller.linkGuestWithEmailAndPassword(
        name: 'Guest',
        surname: 'User',
        email: 'guest@example.com',
        password: 'password123',
      );

      expect(result.isSuccess, isTrue);
      expect(fakeRepo.linkCallCount, 1);
    });

    test('linkGuestWithEmailAndPassword sets error on conflict', () async {
      fakeRepo.linkResult = const Err<AuthUser>(EmailAlreadyInUseFailure());
      final controller = container.read(authControllerProvider.notifier);

      final result = await controller.linkGuestWithEmailAndPassword(
        name: 'Guest',
        surname: 'User',
        email: 'alreadyused@example.com',
        password: 'password123',
      );

      expect(result.isError, isTrue);
      expect(container.read(authControllerProvider).hasError, isTrue);
    });

    test('sendPasswordResetEmail and sendEmailVerification', () async {
      final controller = container.read(authControllerProvider.notifier);

      final resetRes = await controller.sendPasswordResetEmail(
        email: 'test@example.com',
      );
      expect(resetRes.isSuccess, isTrue);
      expect(fakeRepo.resetCallCount, 1);

      final verifyRes = await controller.sendEmailVerification();
      expect(verifyRes.isSuccess, isTrue);
      expect(fakeRepo.verificationCallCount, 1);
    });

    test('reloadUser and signOut', () async {
      final controller = container.read(authControllerProvider.notifier);

      final reloadRes = await controller.reloadUser();
      expect(reloadRes.isSuccess, isTrue);
      expect(fakeRepo.reloadCallCount, 1);

      final signOutRes = await controller.signOut();
      expect(signOutRes.isSuccess, isTrue);
      expect(fakeRepo.signOutCallCount, 1);
    });

    test('signInWithGoogle success transitions state to data(null)', () async {
      final controller = container.read(authControllerProvider.notifier);

      final result = await controller.signInWithGoogle();

      expect(result.isSuccess, isTrue);
      expect(fakeRepo.googleSignInCallCount, 1);
      expect(
        container.read(authControllerProvider),
        const AsyncValue<void>.data(null),
      );
    });

    test('signInWithGoogle cancellation keeps normal data(null) state',
        () async {
      fakeRepo.googleSignInResult = const Err<AuthUser>(AuthCancelledFailure());
      final controller = container.read(authControllerProvider.notifier);

      final result = await controller.signInWithGoogle();

      expect(result, isA<Err<AuthUser>>());
      expect((result as Err<AuthUser>).failure, isA<AuthCancelledFailure>());
      expect(
        container.read(authControllerProvider),
        const AsyncValue<void>.data(null),
      );
    });

    test('signInWithGoogle provider conflict and bootstrap failures set error',
        () async {
      final controller = container.read(authControllerProvider.notifier);

      fakeRepo.googleSignInResult = const Err<AuthUser>(
        AccountExistsWithDifferentCredentialFailure(),
      );
      final conflictRes = await controller.signInWithGoogle();
      expect(conflictRes.isError, isTrue);
      expect(container.read(authControllerProvider).hasError, isTrue);

      fakeRepo.googleSignInResult =
          const Err<AuthUser>(ProfileBootstrapFailure());
      final bootstrapRes = await controller.signInWithGoogle();
      expect(bootstrapRes.isError, isTrue);
      expect(container.read(authControllerProvider).hasError, isTrue);
    });

    test('signInWithGoogle prevents concurrent double submission', () async {
      final completer = Completer<Result<AuthUser>>();
      fakeRepo.googleSignInCompleter = completer;
      final controller = container.read(authControllerProvider.notifier);

      final firstFuture = controller.signInWithGoogle();
      expect(container.read(authControllerProvider).isLoading, isTrue);

      final secondResult = await controller.signInWithGoogle();
      expect(secondResult.isError, isTrue);
      expect(fakeRepo.googleSignInCallCount, 1);

      completer.complete(
        const Success(AuthUser(
          id: 'google-uid-1',
          email: 'user1@example.com',
          displayName: 'Google One',
          isAnonymous: false,
          isEmailVerified: true,
        )),
      );

      final firstResult = await firstFuture;
      expect(firstResult.isSuccess, isTrue);
      expect(container.read(authControllerProvider).isLoading, isFalse);
    });

    test('resolveInitialDisplayName and sanitizeInitialDisplayName fallbacks',
        () {
      expect(
        FirebaseAuthRepository.resolveInitialDisplayName(
          userDisplayName: 'Ada Lovelace',
          providerDisplayName: 'Ignored',
          email: 'ada@example.com',
        ),
        'Ada Lovelace',
      );
      expect(
        FirebaseAuthRepository.resolveInitialDisplayName(
          userDisplayName: '   ',
          providerDisplayName: null,
          email: 'ada.lovelace@example.com',
        ),
        'ada.lovelace',
      );
      expect(
        FirebaseAuthRepository.resolveInitialDisplayName(
          userDisplayName: null,
          providerDisplayName: null,
          email: null,
        ),
        'TaskMapFlow User',
      );
      final overlong = 'A' * 140;
      expect(
        FirebaseProfileRepository.sanitizeInitialDisplayName(overlong).length,
        100,
      );
    });

    test('ensureProfileExists creates once and preserves user edits on repeat',
        () async {
      final profileRepo = FakeProfileRepository();

      final createdRes = await profileRepo.ensureProfileExists(
        userId: 'google-uid-1',
        displayName: 'Google Original',
      );
      expect(createdRes.isSuccess, isTrue);
      final created = (createdRes as Success<UserProfile>).value;
      expect(created.displayName, 'Google Original');
      expect(created.bio, '');
      expect(created.githubUrl, '');

      // User edits bio, GitHub URL, and display name
      await profileRepo.saveProfile(
        created.copyWith(
          displayName: 'Custom Display Name',
          bio: 'Mobile developer',
          githubUrl: 'https://github.com/taskmapflow',
        ),
      );

      // Repeat sign-in must NOT overwrite user edits with Google profile data
      final repeatRes = await profileRepo.ensureProfileExists(
        userId: 'google-uid-1',
        displayName: 'Google Original',
      );
      expect(repeatRes.isSuccess, isTrue);
      final preserved = (repeatRes as Success<UserProfile>).value;
      expect(preserved.displayName, 'Custom Display Name');
      expect(preserved.bio, 'Mobile developer');
      expect(preserved.githubUrl, 'https://github.com/taskmapflow');
    });
  });
}
