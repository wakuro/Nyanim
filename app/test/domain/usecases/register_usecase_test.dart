import 'package:anima/core/result.dart';
import 'package:anima/domain/entities/user.dart';
import 'package:anima/domain/repositories/auth_repository.dart';
import 'package:anima/domain/usecases/register_usecase.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockAuthRepository extends Mock implements AuthRepository {}

void main() {
  late MockAuthRepository repository;
  late RegisterUseCase useCase;

  const user = User(
    id: 'u1',
    email: 'new@anima.fr',
    role: 'member',
    isEmailVerified: false,
  );
  const tokens = AuthTokens(
    accessToken: 'access',
    refreshToken: 'refresh',
    expiresIn: 3600,
    deviceId: 'device-1',
  );

  setUp(() {
    repository = MockAuthRepository();
    useCase = RegisterUseCase(repository);
  });

  test('délègue à AuthRepository.register avec les mêmes arguments', () async {
    when(
      () => repository.register(
        'new@anima.fr',
        'un-mot-de-passe-solide',
        'Nouveau',
      ),
    ).thenAnswer(
      (_) async => const Result<(User, AuthTokens, bool), AppFailure>.ok((
        user,
        tokens,
        true,
      )),
    );

    final result = await useCase(
      'new@anima.fr',
      'un-mot-de-passe-solide',
      'Nouveau',
    );

    expect(result.valueOrNull?.$1, user);
    expect(result.valueOrNull?.$3, isTrue);
    verify(
      () => repository.register(
        'new@anima.fr',
        'un-mot-de-passe-solide',
        'Nouveau',
      ),
    ).called(1);
  });

  test('propage l\'échec renvoyé par le dépôt', () async {
    when(() => repository.register(any(), any(), any())).thenAnswer(
      (_) async => const Result<(User, AuthTokens, bool), AppFailure>.err(
        AppFailure(code: 'email_taken', message: 'Adresse déjà utilisée'),
      ),
    );

    final result = await useCase(
      'dup@anima.fr',
      'un-mot-de-passe-solide',
      null,
    );

    expect(result.isErr, isTrue);
    expect(result.errorOrNull?.code, 'email_taken');
  });
}
