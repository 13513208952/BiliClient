import 'dart:io';
import 'package:PiliPlus/nostalgia/engine/device_budget.dart';
import 'package:flutter/services.dart';

typedef AvailabilitySupportStatus = ({
  bool enabled,
  int pending,
  int results,
  bool coolingDown,
});

abstract final class AvailabilitySupportService {
  static const _channel = MethodChannel(
    'com.bilibilitakemeback/availability-support',
  );

  static Future<DeviceBudget?> recommendationDevice() async {
    if (!Platform.isAndroid) return null;
    try {
      final data = await _channel.invokeMapMethod<String, Object?>(
        'recommendationDevice',
      );
      if (data == null) return null;
      return DeviceBudget(
        total: data['total'] as int,
        available: data['available'] as int,
        battery: data['battery'] as int,
        charging: data['charging'] as bool,
        saving: data['saving'] as bool,
        idle: data['idle'] as bool,
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static Future<String> exchange(String request) async =>
      (await _channel.invokeMethod<String>('exchange', request))!;

  static Future<AvailabilitySupportStatus> status() async {
    final status = (await _channel.invokeMapMethod<String, Object?>('status'))!;
    return (
      enabled: status['enabled'] as bool,
      pending: status['pending'] as int,
      results: status['results'] as int,
      coolingDown: status['coolingDown'] as bool,
    );
  }

  static Future<void> setEnabled(bool enabled) async {
    await _channel.invokeMethod<void>('setEnabled', enabled);
  }

  static Future<void> setHangMode(bool enabled) =>
      _channel.invokeMethod<void>('setHangMode', enabled);

  static Future<void> archiveAndClear(String directory) =>
      _channel.invokeMethod<void>('archiveAndClear', directory);

  static Future<int?> importCandidates() =>
      _channel.invokeMethod<int>('importCandidates');

  static Future<int?> exportResults() =>
      _channel.invokeMethod<int>('exportResults');
}
