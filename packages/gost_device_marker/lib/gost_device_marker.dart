import 'package:flutter/services.dart';

/// Reads and writes a marker in platform storage excluded from app backups.
class GostDeviceMarker {
  static const MethodChannel _channel =
      MethodChannel('gost_device_marker');

  Future<String?> read() =>
      _channel.invokeMethod<String>('readMarker');

  Future<void> write(String value) =>
      _channel.invokeMethod<void>('writeMarker', {'value': value});
}
