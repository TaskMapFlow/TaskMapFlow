import 'package:task_map_flow/core/result/result.dart';
import 'package:task_map_flow/features/profile/domain/models/user_profile.dart';

abstract interface class ProfileRepository {
  Stream<Result<UserProfile?>> watchProfile(String userId);

  Future<Result<UserProfile?>> getProfile(String userId);

  /// Idempotently ensures a `users/{userId}` document exists.
  ///
  /// Creates a baseline profile if none exists yet, and returns the existing
  /// profile untouched without overwriting user edits (name, bio, GitHub URL).
  Future<Result<UserProfile>> ensureProfileExists({
    required String userId,
    required String displayName,
  });

  Future<Result<UserProfile>> saveProfile(UserProfile profile);
}
