import '../../core/result.dart';
import '../entities/user.dart';
import '../repositories/auth_repository.dart';

class LoginUseCase {
  const LoginUseCase(this._repository);

  final AuthRepository _repository;

  Future<Result<(User, AuthTokens, bool needsOnboarding), AppFailure>> call(
    String email,
    String password,
  ) {
    return _repository.login(email, password);
  }
}
