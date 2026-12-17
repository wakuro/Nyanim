import '../../core/result.dart';
import '../entities/user.dart';
import '../repositories/auth_repository.dart';

class RegisterUseCase {
  const RegisterUseCase(this._repository);
  final AuthRepository _repository;

  Future<Result<(User, AuthTokens, bool needsOnboarding), AppFailure>> call(
    String email,
    String password,
    String? displayName, {
    bool useGuestChoices = false,
  }) {
    return _repository.register(
      email,
      password,
      displayName,
      useGuestChoices: useGuestChoices,
    );
  }
}
