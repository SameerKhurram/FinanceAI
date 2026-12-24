import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:firebase_auth/firebase_auth.dart';

import '../models/finance_transaction.dart';
import '../models/monthly_spending_prediction.dart';
import '../utils/monthly_spending_aggregator.dart';
import 'backend_endpoint_policy.dart';
import 'transaction_service.dart';

enum PredictionFailureKind {
  configuration,
  unauthenticated,
  insufficientHistory,
  invalidHistory,
  network,
  malformedResponse,
  server,
}

class PredictionServiceException implements Exception {
  const PredictionServiceException(
    this.kind,
    this.message, {
    this.code,
    this.availableMonths,
    this.requiredMonths,
  });
  final PredictionFailureKind kind;
  final String message;
  final String? code;
  final int? availableMonths;
  final int? requiredMonths;
  @override
  String toString() => message;
}

class SpendingPredictionService {
  SpendingPredictionService({
    http.Client? httpClient,
    String? baseUrl,
    TransactionService? transactionService,
    Duration? timeout,
    Future<String?> Function()? idTokenProvider,
  }) : _client = httpClient ?? http.Client(),
       _baseUrl =
           baseUrl ??
           const String.fromEnvironment(
             'SPENDING_PREDICTION_API_URL',
             defaultValue: String.fromEnvironment('FINANCEAI_BACKEND_BASE_URL'),
           ),
       _transactions = transactionService,
       _timeout = timeout ?? const Duration(seconds: 8),
       _idTokenProvider = idTokenProvider ?? _defaultIdToken;

  final http.Client _client;
  final String _baseUrl;
  final TransactionService? _transactions;
  final Duration _timeout;
  final Future<String?> Function() _idTokenProvider;

  static Future<String?> _defaultIdToken() async =>
      await FirebaseAuth.instance.currentUser?.getIdToken();

  Future<MonthlySpendingPrediction> predictForCurrentUser({
    DateTime? referenceDate,
  }) async {
    final transactions = await (_transactions ?? TransactionService())
        .getTransactions();
    return predictFromTransactions(transactions, referenceDate: referenceDate);
  }

  Future<MonthlySpendingPrediction> predictFromTransactions(
    Iterable<FinanceTransaction> transactions, {
    DateTime? referenceDate,
  }) async {
    final base = parseBackendBaseUrl(_baseUrl);
    if (base == null) {
      throw const PredictionServiceException(
        PredictionFailureKind.configuration,
        'Prediction API URL is not configured.',
      );
    }
    final uri = base.resolve('/api/v1/predictions/next-month');
    final months = MonthlySpendingAggregator.aggregate(
      transactions,
      referenceDate: referenceDate,
    );
    http.Response response;
    try {
      final token = await _idTokenProvider();
      if (token == null || token.trim().isEmpty) {
        throw const PredictionServiceException(
          PredictionFailureKind.unauthenticated,
          'Sign in to request a spending prediction.',
        );
      }
      response = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'monthly_spending': months.map((m) => m.toJson()).toList(),
            }),
          )
          .timeout(_timeout);
    } on PredictionServiceException {
      rethrow;
    } on Object {
      throw const PredictionServiceException(
        PredictionFailureKind.network,
        'Unable to reach the prediction service. Please retry.',
      );
    }
    Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw const PredictionServiceException(
        PredictionFailureKind.malformedResponse,
        'The prediction service returned an invalid response.',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const PredictionServiceException(
        PredictionFailureKind.malformedResponse,
        'The prediction service returned an invalid response.',
      );
    }
    if (response.statusCode == 200) {
      try {
        return MonthlySpendingPrediction.fromJson(decoded);
      } on FormatException {
        throw const PredictionServiceException(
          PredictionFailureKind.malformedResponse,
          'The prediction service returned an invalid response.',
        );
      }
    }
    final code = decoded['code'];
    if (code is! String || code.isEmpty) {
      throw const PredictionServiceException(
        PredictionFailureKind.malformedResponse,
        'The prediction service returned an invalid response.',
      );
    }
    if (response.statusCode == 422 && code == 'INSUFFICIENT_HISTORY') {
      throw PredictionServiceException(
        PredictionFailureKind.insufficientHistory,
        'More completed months are needed for a prediction.',
        code: code,
        availableMonths: decoded['available_months'] is int
            ? decoded['available_months'] as int
            : null,
        requiredMonths: decoded['required_months'] is int
            ? decoded['required_months'] as int
            : null,
      );
    }
    if (response.statusCode == 400 || response.statusCode == 422) {
      throw PredictionServiceException(
        PredictionFailureKind.invalidHistory,
        'The spending history could not be used for prediction.',
        code: code,
      );
    }
    throw PredictionServiceException(
      PredictionFailureKind.server,
      'The prediction service is unavailable. Please retry.',
      code: code,
    );
  }
}
