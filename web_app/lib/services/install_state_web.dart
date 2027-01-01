import 'package:web/web.dart' as web;

/// True when launched from the home screen: iOS sets
/// `navigator.standalone`, other browsers match display-mode standalone.
bool get isStandaloneApp {
  try {
    if (web.window.matchMedia('(display-mode: standalone)').matches) {
      return true;
    }
  } catch (_) {}
  try {
    final navigator = web.window.navigator as dynamic;
    return navigator.standalone == true;
  } catch (_) {
    return false;
  }
}

/// True on iPhone/iPad (including iPadOS reporting as Mac with touch).
bool get isIosBrowser {
  final agent = web.window.navigator.userAgent;
  if (agent.contains('iPhone') ||
      agent.contains('iPad') ||
      agent.contains('iPod')) {
    return true;
  }
  return agent.contains('Macintosh') && web.window.navigator.maxTouchPoints > 1;
}
