import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:firebase_auth/firebase_auth.dart';

import '../models/expense_category.dart';
import 'backend_endpoint_policy.dart';

class CategorySuggestion {
  const CategorySuggestion({required this.category, this.confidence});

  final String category;
  final double? confidence;
}

abstract class CategorizationClient {
  Future<bool> isAvailable();

  Future<CategorySuggestion?> suggestCategory({
    required String description,
    double? amount,
  });
}

/// HTTP client for the future Flask/TF-IDF + Logistic Regression backend.
///
/// This does not invent categories. If the API URL is unset or the backend
/// is unreachable, [isAvailable] is false and suggestions are null.
class HttpCategorizationClient implements CategorizationClient {
  HttpCategorizationClient({
    http.Client? httpClient,
    String? baseUrl,
    Future<String?> Function()? idTokenProvider,
  }) : _httpClient = httpClient ?? http.Client(),
       _baseUrl =
           baseUrl ??
           const String.fromEnvironment(
             'CATEGORIZATION_API_URL',
             defaultValue: String.fromEnvironment('FINANCEAI_BACKEND_BASE_URL'),
           ),
       _idTokenProvider = idTokenProvider ?? _defaultIdToken;

  final http.Client _httpClient;
  final String _baseUrl;
  final Future<String?> Function() _idTokenProvider;

  static Future<String?> _defaultIdToken() async =>
      await FirebaseAuth.instance.currentUser?.getIdToken();

  Uri? get _healthUri => _absolute('/health');
  Uri? get _categorizeUri => _absolute('/api/categorize');

  @override
  Future<bool> isAvailable() async {
    final uri = _healthUri;
    if (uri == null) {
      return false;
    }

    try {
      final response = await _httpClient
          .get(uri)
          .timeout(const Duration(seconds: 5));
      return response.statusCode >= 200 && response.statusCode < 300;
    } on Object {
      return false;
    }
  }

  @override
  Future<CategorySuggestion?> suggestCategory({
    required String description,
    double? amount,
  }) async {
    final uri = _categorizeUri;
    if (uri == null || description.trim().isEmpty) {
      return null;
    }

    try {
      final token = await _idTokenProvider();
      if (token == null || token.trim().isEmpty) return null;
      final amountField = amount == null ? null : {'amount': amount};
      final response = await _httpClient
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'description': description.trim(),
              ...?amountField,
            }),
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }

      final category = decoded['category'] as String?;
      if (category == null || category.trim().isEmpty) {
        return null;
      }

      return CategorySuggestion(
        category: ExpenseCategories.normalize(category),
        confidence: (decoded['confidence'] as num?)?.toDouble(),
      );
    } on Object {
      return null;
    }
  }

  Uri? _absolute(String path) {
    final base = parseBackendBaseUrl(_baseUrl);
    return base?.resolve(path);
  }
}

class CategorizationService {
  CategorizationService({CategorizationClient? client})
    : _client = client ?? HttpCategorizationClient();

  final CategorizationClient _client;

  Future<bool> isBackendAvailable() => _client.isAvailable();

  Future<CategorySuggestion?> suggestCategory({
    required String description,
    double? amount,
  }) {
    return _client.suggestCategory(description: description, amount: amount);
  }
}
