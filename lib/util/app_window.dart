// The app's native top-level window (window_manager 0.7's native API on
// nativeapi), resolved once and shared by main() and the editor shell.
//
// On Windows nativeapi's WindowManager.getCurrent() only reports the
// *active* window, and ours is still hidden while main() restores the saved
// geometry (the runner shows it on the first frame). So the runner hands the
// HWND over the `madedit2/window` channel (windows/runner/flutter_window.cpp)
// and we wrap it. macOS and Linux find their hidden window themselves.

import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

class AppWindow {
  AppWindow._();

  static const _channel = MethodChannel('madedit2/window');

  static Window? _window;

  /// The resolved window, or null before [resolve] / when there is none
  /// (widget tests, or the platform could not provide one).
  static Window? get current => _window;

  /// Finds the app's window once; later calls return the cached result.
  /// Never throws: any native or channel failure yields null.
  static Future<Window?> resolve() async {
    if (_window != null) return _window;
    try {
      if (Platform.isWindows) {
        final hwnd = await _channel.invokeMethod<int>('hwnd');
        if (hwnd != null && hwnd != 0) {
          // The wrapper only serves to learn the window's id: events are
          // emitted on the instance in nativeapi's window registry, so
          // listeners on a fresh wrapper never fire. Fetch that instance.
          final wrapper = Window.createWithNativeWindow(
            Pointer<Void>.fromAddress(hwnd),
          );
          if (wrapper != null) {
            _window = WindowManager.instance.get(wrapper.id) ?? wrapper;
          }
        }
      } else {
        _window = WindowManager.instance.getCurrent();
      }
    } catch (_) {
      _window = null;
    }
    return _window;
  }
}
