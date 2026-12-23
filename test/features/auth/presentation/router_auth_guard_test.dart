import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:task_map_flow/app/app.dart';
import 'package:task_map_flow/app/router.dart';
import 'package:task_map_flow/features/auth/domain/models/auth_state.dart';
import 'package:task_map_flow/features/auth/domain/models/auth_user.dart';
import 'package:task_map_flow/features/auth/presentation/providers/auth_providers.dart';
import 'package:task_map_flow/features/profile/domain/models/user_profile.dart';
import 'package:task_map_flow/features/profile/presentation/providers/profile_providers.dart';
import 'package:task_map_flow/features/workspaces/domain/models/workspace.dart';
import 'package:task_map_flow/features/workspaces/presentation/providers/workspace_providers.dart';
import '../../../helpers/fake_auth_repository.dart';
import '../../../helpers/fake_profile_repository.dart';
import '../../../helpers/fake_workspace_repository.dart';

void main() {
  late SharedPreferences prefs;
  late FakeAuthRepository fakeRepo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    fakeRepo = FakeAuthRepository(initialStatus: const AuthInitial());
  });

  Widget buildTestApp() {
    return ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authRepositoryProvider.overrideWithValue(fakeRepo),
        workspaceRepositoryProvider
            .overrideWithValue(FakeWorkspaceRepository()),
      ],
      child: const TaskMapFlowApp(
        firebaseReady: true,
        locale: Locale('en'),
      ),
    );
  }

  group('Router Auth Guard Tests', () {
    testWidgets('AuthInitial renders loading screen without flashing home',
        (tester) async {
      await tester.pumpWidget(buildTestApp());
      await tester.pump();

      expect(find.text('Checking session...'), findsOneWidget);
      expect(find.text('TaskMapFlow'), findsNothing);
    });

    testWidgets('AuthUnauthenticated redirects to LoginScreen', (tester) async {
      fakeRepo.setStatus(const AuthUnauthenticated());

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('signInSubmitButton')), findsOneWidget);
      expect(find.text('Home'), findsNothing);
    });

    testWidgets('AuthUnverified redirects to VerifyEmailScreen',
        (tester) async {
      fakeRepo.setStatus(
        const AuthUnverified(
          AuthUser(
            id: 'u-unverified',
            email: 'notverified@example.com',
            displayName: 'Pending',
            isAnonymous: false,
            isEmailVerified: false,
          ),
        ),
      );

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      expect(find.text('Verify Your Email'), findsOneWidget);
      expect(find.text('Home'), findsNothing);
    });

    testWidgets('AuthGuest allows 3-tab shell with guest profile',
        (tester) async {
      fakeRepo.setStatus(
        const AuthGuest(
          AuthUser(
            id: 'g-1',
            email: null,
            displayName: null,
            isAnonymous: true,
            isEmailVerified: false,
          ),
        ),
      );

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Profile'), findsOneWidget);
      expect(find.text('Manage'), findsOneWidget);
    });

    testWidgets(
        'signOut redirects from ProfileScreen to LoginScreen immediately',
        (tester) async {
      fakeRepo.setStatus(
        const AuthAuthenticated(
          AuthUser(
            id: 'u-auth',
            email: 'auth@example.com',
            displayName: 'Auth User',
            isAnonymous: false,
            isEmailVerified: true,
          ),
        ),
      );

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      // Go to Profile tab
      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('profileSignOutButton')), findsOneWidget);

      // Tap Sign Out
      await tester.ensureVisible(find.byKey(const Key('profileSignOutButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('profileSignOutButton')));
      await tester.pumpAndSettle();

      // Confirm dialog
      expect(find.text('Confirm Sign Out'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirmSignOutButton')));
      await tester.pumpAndSettle();

      // Verify redirected to LoginScreen
      expect(find.byKey(const Key('signInSubmitButton')), findsOneWidget);
      expect(fakeRepo.signOutCallCount, 1);
    });

    testWidgets('protected routes redirect back to LoginScreen after sign-out',
        (tester) async {
      fakeRepo.setStatus(
        const AuthAuthenticated(
          AuthUser(
            id: 'u-auth-2',
            email: 'auth2@example.com',
            displayName: 'Auth Two',
            isAnonymous: false,
            isEmailVerified: true,
          ),
        ),
      );

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);

      final element = tester.element(find.byType(TaskMapFlowApp));
      final container = ProviderScope.containerOf(element);

      // Sign out
      await container.read(authControllerProvider.notifier).signOut();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('signInSubmitButton')), findsOneWidget);

      // Attempting to navigate directly to protected routes must redirect to /login
      final router = container.read(routerProvider);
      for (final protectedPath in [
        '/home',
        '/profile',
        '/manage',
        '/workspace/w1'
      ]) {
        router.go(protectedPath);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('signInSubmitButton')), findsOneWidget);
        expect(find.text('Home'), findsNothing);
      }
    });

    testWidgets(
        'switching accounts isolates profile and workspace data immediately',
        (tester) async {
      final profileRepo = FakeProfileRepository();
      final workspaceRepo = FakeWorkspaceRepository();
      final now = DateTime(2026, 1, 1);

      await profileRepo.saveProfile(UserProfile(
        id: 'google-uid-a',
        displayName: 'Account Alpha',
        bio: 'Alpha bio',
        githubUrl: '',
        createdAt: now,
        updatedAt: now,
      ));
      await profileRepo.saveProfile(UserProfile(
        id: 'google-uid-b',
        displayName: 'Account Beta',
        bio: 'Beta bio',
        githubUrl: '',
        createdAt: now,
        updatedAt: now,
      ));

      await workspaceRepo.createWorkspaceWithMapNode(
        name: 'Alpha Secret Workspace',
        type: WorkspaceType.project,
        color: '#7C5CE8',
        ownerId: 'google-uid-a',
        initialX: 100,
        initialY: 100,
        width: 180,
        height: 110,
      );
      await workspaceRepo.createWorkspaceWithMapNode(
        name: 'Beta Private Workspace',
        type: WorkspaceType.lesson,
        color: '#22C55E',
        ownerId: 'google-uid-b',
        initialX: 100,
        initialY: 100,
        width: 180,
        height: 110,
      );

      fakeRepo.setStatus(
        const AuthAuthenticated(
          AuthUser(
            id: 'google-uid-a',
            email: 'alpha@example.com',
            displayName: 'Account Alpha',
            isAnonymous: false,
            isEmailVerified: true,
          ),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            authRepositoryProvider.overrideWithValue(fakeRepo),
            profileRepositoryProvider.overrideWithValue(profileRepo),
            workspaceRepositoryProvider.overrideWithValue(workspaceRepo),
          ],
          child: const TaskMapFlowApp(
            firebaseReady: true,
            locale: Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Account A sees Alpha workspace & profile
      expect(find.text('Alpha Secret Workspace'), findsOneWidget);
      expect(find.text('Beta Private Workspace'), findsNothing);

      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();
      expect(find.text('Account Alpha'), findsOneWidget);
      expect(find.text('Alpha bio'), findsOneWidget);

      // Sign out Account A
      final element = tester.element(find.byType(TaskMapFlowApp));
      final container = ProviderScope.containerOf(element);
      await container.read(authControllerProvider.notifier).signOut();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('signInSubmitButton')), findsOneWidget);

      // Sign in Account B
      fakeRepo.setStatus(
        const AuthAuthenticated(
          AuthUser(
            id: 'google-uid-b',
            email: 'beta@example.com',
            displayName: 'Account Beta',
            isAnonymous: false,
            isEmailVerified: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Account B sees ONLY Beta workspace, NEVER Alpha workspace
      expect(find.text('Beta Private Workspace'), findsOneWidget);
      expect(find.text('Alpha Secret Workspace'), findsNothing);

      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();
      expect(find.text('Account Beta'), findsOneWidget);
      expect(find.text('Beta bio'), findsOneWidget);
      expect(find.text('Account Alpha'), findsNothing);
      expect(find.text('Alpha bio'), findsNothing);
    });
  });
}
