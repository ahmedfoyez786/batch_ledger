/// Non-web fallback so unit tests can import the Drive service.
Future<String> requestGoogleAccessToken({
  required String clientId,
  required String scope,
  required bool interactive,
  String? loginHint,
}) => throw UnsupportedError('Google sign-in is only available on the web.');

Future<void> revokeGoogleAccessToken(String accessToken) async {}
