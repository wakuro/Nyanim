/// Résultat scellé : la couche métier ne lève jamais d'exception, elle
/// retourne un [Result]. L'UI est forcée de traiter l'échec au moment de
/// l'appel, pas via un `try/catch` oublié trois écrans plus loin.
sealed class Result<T, E> {
  const Result();

  const factory Result.ok(T value) = Ok<T, E>;
  const factory Result.err(E error) = Err<T, E>;

  bool get isOk => this is Ok<T, E>;
  bool get isErr => this is Err<T, E>;

  R when<R>({
    required R Function(T value) ok,
    required R Function(E error) err,
  }) {
    final self = this;
    if (self is Ok<T, E>) return ok(self.value);
    if (self is Err<T, E>) return err(self.error);
    throw StateError('Unreachable');
  }

  T? get valueOrNull => switch (this) {
    Ok<T, E>(:final value) => value,
    Err<T, E>() => null,
  };

  Result<R, E> flatMap<R>(Result<R, E> Function(T value) transform) =>
      switch (this) {
        Ok<T, E>(:final value) => transform(value),
        Err<T, E>(:final error) => Result.err(error),
      };

  E? get errorOrNull => switch (this) {
    Ok<T, E>() => null,
    Err<T, E>(:final error) => error,
  };

  Result<R, E> map<R>(R Function(T value) transform) => switch (this) {
    Ok<T, E>(:final value) => Result.ok(transform(value)),
    Err<T, E>(:final error) => Result.err(error),
  };
}

final class Ok<T, E> extends Result<T, E> {
  const Ok(this.value);
  final T value;
}

final class Err<T, E> extends Result<T, E> {
  const Err(this.error);
  final E error;
}

/// Erreur applicative uniforme, dérivée du format RFC 7807 renvoyé par le
/// serveur (voir `contracts/sync-protocol.md`).
/// Substitut de `void` explicite pour [Result.ok].
enum Unit { value }

class AppFailure {
  const AppFailure({
    required this.code,
    required this.message,
    this.statusCode,
  });

  factory AppFailure.network(String message) =>
      AppFailure(code: 'network_error', message: message);

  factory AppFailure.unknown(String message) =>
      AppFailure(code: 'unknown_error', message: message);

  final String code;
  final String message;
  final int? statusCode;

  bool get isAuthError => code == 'unauthenticated' || statusCode == 401;

  @override
  String toString() => 'AppFailure($code: $message)';
}
