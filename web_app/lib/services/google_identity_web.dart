import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Google Identity Services (GIS) token flow for the web.
///
/// This requests an OAuth access token for exactly one scope
/// (`drive.file`) from the existing BatchLedger Web OAuth client. The
/// deployment origin must be listed under that client's Authorized
/// JavaScript origins in Google Cloud, or Google refuses the request.
///
/// Interactive requests show Google's account/consent popup. Silent
/// requests (`prompt: ''`) return a token without UI when the tutor has
/// already granted access in this browser, and fail otherwise; callers
/// treat that failure as "tap Back up now / reconnect".
Future<String> requestGoogleAccessToken({
  required String clientId,
  required String scope,
  required bool interactive,
  String? loginHint,
}) async {
  final oauth2 = await _waitForOauth2();
  final completer = Completer<String>();

  void onResponse(JSObject response) {
    if (completer.isCompleted) return;
    final error = response.getProperty('error'.toJS);
    if (error != null && !error.isUndefinedOrNull) {
      completer.completeError(
        StateError('Google sign-in failed: ${error.dartify()}'),
      );
      return;
    }
    final token = response.getProperty('access_token'.toJS);
    final value = token?.dartify()?.toString() ?? '';
    if (value.isEmpty) {
      completer.completeError(
        StateError('Google sign-in did not return an access token.'),
      );
    } else {
      completer.complete(value);
    }
  }

  void onError(JSObject error) {
    if (completer.isCompleted) return;
    final type = error.getProperty('type'.toJS)?.dartify()?.toString() ?? '';
    completer.completeError(
      StateError(
        type == 'popup_closed'
            ? 'Google sign-in was cancelled.'
            : 'Google sign-in could not open. Allow popups for this site '
                  'and try again.',
      ),
    );
  }

  final config = JSObject()
    ..setProperty('client_id'.toJS, clientId.toJS)
    ..setProperty('scope'.toJS, scope.toJS)
    ..setProperty('callback'.toJS, onResponse.toJS)
    ..setProperty('error_callback'.toJS, onError.toJS);
  if (loginHint != null && loginHint.isNotEmpty) {
    config.setProperty('hint'.toJS, loginHint.toJS);
  }

  final client = oauth2.callMethod('initTokenClient'.toJS, config) as JSObject;
  final override = JSObject()
    ..setProperty('prompt'.toJS, (interactive ? 'consent' : '').toJS);
  client.callMethod('requestAccessToken'.toJS, override);

  return completer.future.timeout(
    const Duration(minutes: 3),
    onTimeout: () => throw StateError('Google sign-in timed out. Try again.'),
  );
}

Future<void> revokeGoogleAccessToken(String accessToken) async {
  try {
    final oauth2 = await _waitForOauth2();
    oauth2.callMethod('revoke'.toJS, accessToken.toJS);
  } catch (_) {
    // Revoking is best-effort; local disconnect still proceeds.
  }
}

/// The GIS script is loaded from index.html; wait briefly for it so a
/// slow network does not break the first Connect tap.
Future<JSObject> _waitForOauth2() async {
  for (var attempt = 0; attempt < 50; attempt++) {
    final google = globalContext.getProperty('google'.toJS);
    if (google != null && !google.isUndefinedOrNull) {
      final accounts = (google as JSObject).getProperty('accounts'.toJS);
      if (accounts != null && !accounts.isUndefinedOrNull) {
        final oauth2 = (accounts as JSObject).getProperty('oauth2'.toJS);
        if (oauth2 != null && !oauth2.isUndefinedOrNull) {
          return oauth2 as JSObject;
        }
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  throw StateError(
    'Google sign-in could not load. Check your internet connection.',
  );
}
