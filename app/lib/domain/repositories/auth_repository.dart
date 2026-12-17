import '../../core/result.dart';
import '../entities/user.dart';

abstract interface class AuthRepository {
  Future<Result<(User, AuthTokens, bool needsOnboarding), AppFailure>> login(
    String email,
    String password,
  );

  Future<Result<(User, AuthTokens, bool needsOnboarding), AppFailure>> register(
    String email,
    String password,
    String? displayName, {
    bool useGuestChoices = false,
  });

  Future<Result<Unit, AppFailure>> logout();

  Future<bool> get isAuthenticated;

  Stream<bool> get authStateChanges;
}
