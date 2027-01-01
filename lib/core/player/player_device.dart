import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Volume, screen brightness, small window and network type on Android.
/// Elsewhere the calls answer null and the player hides what needs them.
class PlayerDevice {
  PlayerDevice._();

  static const MethodChannel _channel = MethodChannel('stream_app/player_device');

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// True while the app is shown as a small floating window.
  static final ValueNotifier<bool> inPip = ValueNotifier(false);

  static Future<T?> _call<T>(String method, [Object? args]) async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<T>(method, args);
    } catch (_) {
      return null;
    }
  }

  static Future<double?> volume() => _call('volume');
  static Future<double?> setVolume(double level) => _call('setVolume', level);
  static Future<double?> brightness() => _call('brightness');
  static Future<void> setBrightness(double level) => _call('setBrightness', level);

  /// Gives the brightness back to the system.
  static Future<void> resetBrightness() => _call('setBrightness', -1.0);

  /// Whether the connection is paid by volume (mobile data).
  static Future<bool> metered() async => await _call<bool>('metered') ?? false;

  /// Lets the viewer choose a video and returns its address and file name.
  static Future<({String uri, String? name})?> pickVideo() async {
    final picked = await _call<Map<Object?, Object?>>('pickVideo');
    final uri = picked?['uri'];
    return uri is String ? (uri: uri, name: picked!['name'] as String?) : null;
  }

  static Future<bool> canPip() async {
    if (!supported) return false;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'pipChanged') inPip.value = call.arguments == true;
    });
    return await _call<bool>('canPip') ?? false;
  }

  static Future<bool> enterPip(Size size) async =>
      await _call<bool>('pip', {
        'width': size.width.round(),
        'height': size.height.round(),
      }) ??
      false;
}
