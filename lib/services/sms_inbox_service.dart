import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'sms/generic_financial_sms_parser.dart';
import 'sms/sms_transaction_parser.dart';

class SmsInboxService {
  SmsInboxService({
    SmsParserRegistry? parserRegistry,
    MethodChannel? channel,
  }) : _parserRegistry = parserRegistry ?? SmsParserRegistry(),
       _channel = channel ??
           const MethodChannel('com.example.ai_finance_app/sms');

  final SmsParserRegistry _parserRegistry;
  final MethodChannel _channel;

  bool get isPlatformSupported => !kIsWeb && Platform.isAndroid;

  Future<PermissionStatus> requestPermission() {
    return Permission.sms.request();
  }

  Future<bool> hasPermission() async {
    return Permission.sms.isGranted;
  }

  Future<List<ParsedSmsTransaction>> readFinancialMessages({
    int maxCount = 200,
    Duration lookback = const Duration(days: 30),
  }) async {
    if (!isPlatformSupported) {
      throw const SmsInboxException(
        'SMS transaction detection is only available on Android devices.',
      );
    }

    final granted = await hasPermission();
    if (!granted) {
      throw const SmsInboxException(
        'SMS permission is required to detect bank transaction messages.',
      );
    }

    final sinceMillis = DateTime.now().subtract(lookback).millisecondsSinceEpoch;
    final raw = await _channel.invokeListMethod<dynamic>('readInbox', {
      'maxCount': maxCount,
      'sinceMillis': sinceMillis,
    });

    if (raw == null) {
      return const [];
    }

    final parsed = <ParsedSmsTransaction>[];
    for (final item in raw) {
      if (item is! Map) {
        continue;
      }
      final message = DeviceSmsMessage(
        address: item['address'] as String?,
        body: (item['body'] as String?) ?? '',
        receivedAt: _dateFromMillis(item['date']),
      );
      final result = _parserRegistry.parse(message);
      if (result.isFinancial) {
        parsed.add(result);
      }
    }
    return parsed;
  }

  DateTime? _dateFromMillis(Object? value) {
    if (value is int) {
      return DateTime.fromMillisecondsSinceEpoch(value);
    }
    if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(value.toInt());
    }
    return null;
  }
}

class SmsInboxException implements Exception {
  const SmsInboxException(this.message);

  final String message;

  @override
  String toString() => message;
}
