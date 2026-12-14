class User {
  const User({
    required this.id,
    required this.email,
    required this.role,
    required this.isEmailVerified,
    this.displayName,
    this.avatarUrl,
  });

  final String id;
  final String email;
  final String? displayName;
  final String? avatarUrl;
  final String role;
  final bool isEmailVerified;
}

class AuthTokens {
  const AuthTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresIn,
    required this.deviceId,
    this.tokenType = 'Bearer',
  });

  final String accessToken;
  final String refreshToken;
  final String tokenType;
  final int expiresIn;
  final String deviceId;
}

class Preferences {
  static String preferredVersion(Iterable<String> langs) =>
      langs.where((lang) => lang == 'vf' || lang == 'vostfr').firstOrNull ??
      'vostfr';

  const Preferences({
    this.preferredLangs = const ['vostfr'],
    this.preferredResolutions = const ['1080p'],
    this.preferredCodecs = const [],
    this.maxFileSizeMb,
    this.minSeeders = 0,
    this.dataSaver = false,
    this.preferMultiAudio = false,
    this.onboardingCompleted = false,
  });

  final List<String> preferredLangs;
  final List<String> preferredResolutions;
  final List<String> preferredCodecs;
  final int? maxFileSizeMb;
  final int minSeeders;
  final bool dataSaver;
  final bool preferMultiAudio;
  final bool onboardingCompleted;
}
