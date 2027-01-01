import 'dart:io';

import 'package:flutter/services.dart';

/// What kind of device Lumora runs on, asked once at startup.
class Device {
  Device._();

  /// An Android TV, Google TV or Fire TV: driven by a remote, so the arrow keys move
  /// between buttons instead of seeking or changing the volume.
  static bool tv = false;

  static Future<void> load() async {
    if (!Platform.isAndroid) return;
    try {
      tv = await const MethodChannel('lumora/device').invokeMethod<bool>('isTv').timeout(const Duration(seconds: 2)) ?? false;
    } catch (_) {
      tv = false; // an older build, or no answer: treat it as a phone
    }
  }
}
