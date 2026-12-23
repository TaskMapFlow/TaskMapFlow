import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:task_map_flow/core/errors/failure.dart';
import 'package:task_map_flow/core/result/result.dart';
import 'package:task_map_flow/features/auth/domain/models/auth_state.dart';
import 'package:task_map_flow/features/auth/domain/models/auth_user.dart';
import 'package:task_map_flow/features/auth/domain/repositories/auth_repository.dart';

/// Callback used to ensure a Firestore `users/{uid}` profile exists after sign-in.
typedef UserProfileBootstrapper = Future<Result<void>> Function({
  required String userId,
  required String displayName,
});

/// Concrete implementation of [AuthRepository] backed by Firebase Authentication
/// and the official Google Sign-In SDK.
class FirebaseAuthRepository implements AuthRepository {
  FirebaseAuthRepository({
    fb.FirebaseAuth? firebaseAuth,
    GoogleSignIn? googleSignIn,
    UserProfileBootstrapper? ensureUserProfile,
  })  : _firebaseAuth = firebaseAuth ?? fb.FirebaseAuth.instance,
        _googleSignIn =
            googleSignIn ?? GoogleSignIn(scopes: const ['email', 'profile']),
        _ensureUserProfile = ensureUserProfile;

  final fb.FirebaseAuth _firebaseAuth;
  final GoogleSignIn _googleSignIn;
  final UserProfileBootstrapper? _ensureUserProfile;

  final StreamController<AuthStatus> _manualStatusController =
      StreamController<AuthStatus>.broadcast();
  bool _isBootstrappingProfile = false;

  /// Resolves a safe, non-empty initial display name (<= 100 chars) for
  /// first-time profile creation without ever overwriting existing profiles.
  static String resolveInitialDisplayName({
    String? userDisplayName,
    String? providerDisplayName,
    String? email,
  }) {
    String? emailLocalPart;
    final trimmedEmail = email?.trim() ?? '';
    final atIndex = trimmedEmail.indexOf('@');
    if (atIndex > 0) {
      emailLocalPart = trimmedEmail.substring(0, atIndex).trim();
    }

    final candidates = [
      userDisplayName?.trim(),
      providerDisplayName?.trim(),
      emailLocalPart,
    ];
    for (final candidate in candidates) {
      if (candidate != null && candidate.isNotEmpty) {
        if (candidate.length <= 100) return candidate;
        final truncated = candidate.substring(0, 100).trim();
        if (truncated.isNotEmpty) return truncated;
      }
    }
    return 'TaskMapFlow User';
  }

  AuthUser _mapFirebaseUser(fb.User user) {
    return AuthUser(
      id: user.uid,
      email: user.email,
      displayName: user.displayName,
      isAnonymous: user.isAnonymous,
      isEmailVerified: user.emailVerified,
    );
  }

  AuthStatus _mapUserToStatus(fb.User? user) {
    if (user == null) {
      return const AuthUnauthenticated();
    }
    final domainUser = _mapFirebaseUser(user);
    if (user.isAnonymous) {
      return AuthGuest(domainUser);
    }
    if (!user.emailVerified) {
      return AuthUnverified(domainUser);
    }
    return AuthAuthenticated(domainUser);
  }

  void _emitManualStatus(AuthStatus status) {
    if (!_manualStatusController.isClosed) {
      _manualStatusController.add(status);
    }
  }

  Failure _mapAuthException(
    fb.FirebaseAuthException e, {
    bool isSignInOrReset = false,
  }) {
    switch (e.code) {
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
      case 'invalid-email':
        return const InvalidCredentialsFailure();
      case 'email-already-in-use':
        return const EmailAlreadyInUseFailure();
      case 'weak-password':
        return const WeakPasswordFailure();
      case 'too-many-requests':
        return const TooManyRequestsFailure();
      case 'credential-already-in-use':
        return const CredentialAlreadyInUseFailure();
      case 'account-exists-with-different-credential':
        return const AccountExistsWithDifferentCredentialFailure();
      case 'operation-not-allowed':
        return const AuthProviderUnavailableFailure();
      case 'network-request-failed':
        return const NetworkFailure();
      default:
        debugPrint(
            '[AuthRepository] Unmapped FirebaseAuthException: ${e.code}');
        return const AuthFailure('Authentication error');
    }
  }

  Failure _mapGooglePlatformException(PlatformException e) {
    final code = e.code.toLowerCase();
    if (code == 'sign_in_canceled' || code == 'canceled') {
      return const AuthCancelledFailure();
    }
    if (code == 'network_error') {
      return const NetworkFailure();
    }
    debugPrint('[AuthRepository] GoogleSignIn PlatformException: ${e.code}');
    return const AuthProviderUnavailableFailure();
  }

  @override
  Stream<AuthStatus> get authStateChanges {
    late StreamController<AuthStatus> controller;
    StreamSubscription<fb.User?>? firebaseSub;
    StreamSubscription<AuthStatus>? manualSub;

    controller = StreamController<AuthStatus>(
      onListen: () {
        firebaseSub = _firebaseAuth.userChanges().listen(
          (fb.User? user) {
            if (_isBootstrappingProfile) {
              return;
            }
            if (!controller.isClosed) {
              controller.add(_mapUserToStatus(user));
            }
          },
          onError: (Object error) {
            debugPrint('[AuthRepository] authStateChanges error: $error');
            if (!controller.isClosed) {
              controller.add(const AuthError('Authentication stream error'));
            }
          },
        );

        manualSub = _manualStatusController.stream.listen((status) {
          if (!controller.isClosed) {
            controller.add(status);
          }
        });
      },
      onCancel: () async {
        await firebaseSub?.cancel();
        await manualSub?.cancel();
        await controller.close();
      },
    );

    return controller.stream;
  }

  @override
  AuthUser? get currentUser {
    final user = _firebaseAuth.currentUser;
    return user != null ? _mapFirebaseUser(user) : null;
  }

  @override
  Future<Result<AuthUser>> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    try {
      final normalizedEmail = email.trim().toLowerCase();
      final credential = await _firebaseAuth.signInWithEmailAndPassword(
        email: normalizedEmail,
        password: password,
      );
      final user = credential.user;
      if (user == null) {
        return const Err(InvalidCredentialsFailure());
      }
      return Success(_mapFirebaseUser(user));
    } on fb.FirebaseAuthException catch (e) {
      return Err(_mapAuthException(e, isSignInOrReset: true));
    } catch (e) {
      debugPrint('[AuthRepository] Email sign-in failed: $e');
      return const Err(UnknownFailure());
    }
  }

  @override
  Future<Result<AuthUser>> signInWithGoogle() async {
    try {
      final googleUser = await _googleSignIn.signIn();
      if (googleUser == null) {
        return const Err(AuthCancelledFailure());
      }

      final googleAuth = await googleUser.authentication;
      if (googleAuth.idToken == null) {
        debugPrint(
            '[AuthRepository] Google authentication returned no idToken');
        return const Err(AuthProviderUnavailableFailure());
      }

      final credential = fb.GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );

      _isBootstrappingProfile = true;
      try {
        final userCredential =
            await _firebaseAuth.signInWithCredential(credential);
        final user = userCredential.user;
        if (user == null) {
          _isBootstrappingProfile = false;
          _emitManualStatus(_mapUserToStatus(_firebaseAuth.currentUser));
          return const Err(AuthFailure('Failed to sign in with Google'));
        }

        final initialDisplayName = resolveInitialDisplayName(
          userDisplayName: user.displayName,
          providerDisplayName: googleUser.displayName,
          email: user.email ?? googleUser.email,
        );

        if (_ensureUserProfile != null) {
          final profileResult = await _ensureUserProfile(
            userId: user.uid,
            displayName: initialDisplayName,
          );
          if (profileResult case Err(:final failure)) {
            debugPrint(
              '[AuthRepository] Profile bootstrap failed for uid=${user.uid}: $failure',
            );
            // Roll back the Firebase session so we never report fake success
            // without a valid users/{uid} document.
            try {
              await _firebaseAuth.signOut();
            } catch (e) {
              debugPrint(
                '[AuthRepository] Failed to roll back Firebase session: $e',
              );
            }
            _isBootstrappingProfile = false;
            _emitManualStatus(const AuthUnauthenticated());
            return const Err(ProfileBootstrapFailure());
          }
        }

        final effectiveUser = _firebaseAuth.currentUser ?? user;
        final domainUser = _mapFirebaseUser(effectiveUser);
        _isBootstrappingProfile = false;
        _emitManualStatus(_mapUserToStatus(effectiveUser));
        return Success(domainUser);
      } catch (_) {
        _isBootstrappingProfile = false;
        _emitManualStatus(_mapUserToStatus(_firebaseAuth.currentUser));
        rethrow;
      }
    } on fb.FirebaseAuthException catch (e) {
      return Err(_mapAuthException(e, isSignInOrReset: true));
    } on PlatformException catch (e) {
      return Err(_mapGooglePlatformException(e));
    } catch (e) {
      debugPrint('[AuthRepository] Unexpected Google sign-in error: $e');
      return const Err(UnknownFailure());
    }
  }

  @override
  Future<Result<AuthUser>> signUpWithEmailAndPassword({
    required String name,
    required String surname,
    required String email,
    required String password,
  }) async {
    try {
      final normalizedEmail = email.trim().toLowerCase();
      final credential = await _firebaseAuth.createUserWithEmailAndPassword(
        email: normalizedEmail,
        password: password,
      );
      final user = credential.user;
      if (user == null) {
        return const Err(AuthFailure('Failed to create account'));
      }

      final fullName = '$name $surname'.trim();
      if (fullName.isNotEmpty) {
        try {
          await user.updateDisplayName(fullName);
        } catch (e) {
          debugPrint(
            '[AuthRepository] Failed to update displayName during signup: $e',
          );
        }
      }

      try {
        await user.sendEmailVerification();
      } catch (e) {
        debugPrint(
          '[AuthRepository] Failed to send email verification during signup: $e',
        );
      }

      return Success(_mapFirebaseUser(user));
    } on fb.FirebaseAuthException catch (e) {
      return Err(_mapAuthException(e));
    } catch (e) {
      return Err(UnknownFailure(e.toString()));
    }
  }

  @override
  Future<Result<void>> sendPasswordResetEmail({required String email}) async {
    try {
      final normalizedEmail = email.trim().toLowerCase();
      await _firebaseAuth.sendPasswordResetEmail(email: normalizedEmail);
      return const Success(null);
    } on fb.FirebaseAuthException catch (e) {
      if (e.code == 'user-not-found') {
        // Prevent email enumeration
        return const Success(null);
      }
      return Err(_mapAuthException(e, isSignInOrReset: true));
    } catch (e) {
      return Err(UnknownFailure(e.toString()));
    }
  }

  @override
  Future<Result<void>> sendEmailVerification() async {
    final user = _firebaseAuth.currentUser;
    if (user == null) {
      return const Err(AuthFailure('No active user'));
    }
    try {
      await user.sendEmailVerification();
      return const Success(null);
    } on fb.FirebaseAuthException catch (e) {
      return Err(_mapAuthException(e));
    } catch (e) {
      return Err(UnknownFailure(e.toString()));
    }
  }

  @override
  Future<Result<AuthUser>> reloadUser() async {
    final user = _firebaseAuth.currentUser;
    if (user == null) {
      return const Err(AuthFailure('No active user'));
    }
    try {
      await user.reload();
      final updated = _firebaseAuth.currentUser ?? user;
      return Success(_mapFirebaseUser(updated));
    } on fb.FirebaseAuthException catch (e) {
      return Err(_mapAuthException(e));
    } catch (e) {
      return Err(UnknownFailure(e.toString()));
    }
  }

  @override
  Future<Result<AuthUser>> signInAnonymously() async {
    try {
      final credential = await _firebaseAuth.signInAnonymously();
      final user = credential.user;
      if (user == null) {
        return const Err(AuthFailure('Failed to start guest session'));
      }
      return Success(_mapFirebaseUser(user));
    } on fb.FirebaseAuthException catch (e) {
      return Err(_mapAuthException(e));
    } catch (e) {
      return Err(UnknownFailure(e.toString()));
    }
  }

  @override
  Future<Result<AuthUser>> linkGuestWithEmailAndPassword({
    required String name,
    required String surname,
    required String email,
    required String password,
  }) async {
    final currentUser = _firebaseAuth.currentUser;
    if (currentUser == null) {
      return const Err(AuthFailure('No active user session to link'));
    }
    try {
      final normalizedEmail = email.trim().toLowerCase();
      final credential = fb.EmailAuthProvider.credential(
        email: normalizedEmail,
        password: password,
      );
      final userCredential = await currentUser.linkWithCredential(credential);
      final linkedUser = userCredential.user ?? currentUser;

      final fullName = '$name $surname'.trim();
      if (fullName.isNotEmpty) {
        try {
          await linkedUser.updateDisplayName(fullName);
        } catch (e) {
          debugPrint(
            '[AuthRepository] Failed to update displayName during link: $e',
          );
        }
      }

      try {
        await linkedUser.sendEmailVerification();
      } catch (e) {
        debugPrint(
          '[AuthRepository] Failed to send email verification during link: $e',
        );
      }

      return Success(_mapFirebaseUser(linkedUser));
    } on fb.FirebaseAuthException catch (e) {
      if (e.code == 'email-already-in-use' ||
          e.code == 'credential-already-in-use') {
        return const Err(
          EmailAlreadyInUseFailure(
            'This email is already registered. Automatic merging is disabled for security.',
          ),
        );
      }
      return Err(_mapAuthException(e));
    } catch (e) {
      return Err(UnknownFailure(e.toString()));
    }
  }

  @override
  Future<Result<void>> signOut() async {
    try {
      // Clear local Google Sign-In session so another Google account can be
      // chosen on the next sign-in, without revoking OAuth consent via
      // disconnect().
      try {
        await _googleSignIn.signOut();
      } catch (e) {
        debugPrint('[AuthRepository] Google SDK signOut skipped/failed: $e');
      }
      await _firebaseAuth.signOut();
      return const Success(null);
    } on fb.FirebaseAuthException catch (e) {
      return Err(_mapAuthException(e));
    } catch (e) {
      debugPrint('[AuthRepository] signOut failed: $e');
      return const Err(UnknownFailure());
    }
  }
}
