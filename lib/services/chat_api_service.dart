import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'backend_endpoint_policy.dart';
import 'chat_intent.dart';
import 'chat_message_memory.dart';
import 'financial_month.dart';

typedef ChatTokenProvider = Future<String?> Function();
typedef ChatSummaryProvider = Future<Map<String, Object?>?> Function();

class ChatApiException implements Exception {
  const ChatApiException(this.message, {this.statusCode, this.requestId});

  final String message;
  final int? statusCode;
  final String? requestId;

  @override
  String toString() => message;
}

class ConversationReply {
  const ConversationReply(
    this.reply,
    this.mode, {
    this.facts = const [],
    this.generationStatus,
  });
  final String reply;
  final String mode;
  final List<FinancialConversationFact> facts;
  final String? generationStatus;
}

class FinancialConversationFact {
  const FinancialConversationFact({
    required this.id,
    required this.operation,
    required this.metric,
    required this.period,
    required this.status,
    required this.amount,
    required this.category,
    required this.values,
  });

  final String id, operation, metric, period, status;
  final double? amount;
  final String? category;
  final Map<String, Object?> values;

  static const _metrics = <String, Set<String>>{
    'get_spending_summary': {
      'spending_total',
      'category_spending',
      'highest_spending',
    },
    'get_category_spending': {'category_spending'},
    'compare_spending': {'spending_comparison'},
    'get_budget_status': {'budget_spent'},
    'get_savings_progress': {'savings_saved'},
    'get_income_summary': {'income', 'expenses', 'net_cash_flow'},
  };

  factory FinancialConversationFact.parse(Object? data) {
    if (data is! Map ||
        data['id'] is! String ||
        data['operation'] is! String ||
        data['metric'] is! String ||
        !(_metrics[data['operation']]?.contains(data['metric']) ?? false) ||
        !RegExp(r'^F[1-9][0-9]?$').hasMatch(data['id'] as String) ||
        data['period'] is! String ||
        !RegExp(
          r'^\d{4}-(?:0[1-9]|1[0-2])$',
        ).hasMatch(data['period'] as String) ||
        !{'available', 'no_records'}.contains(data['status']) ||
        data['currency'] != 'PKR' ||
        data['provenance'] is! Map ||
        (data['provenance'] as Map)['source'] != 'authenticated_firestore' ||
        (data['provenance'] as Map)['calculation'] != 'financeai_v1' ||
        (data['status'] == 'available' && data['amount'] == null) ||
        (data['status'] == 'no_records' && data['amount'] != null) ||
        (data['amount'] != null &&
            (data['amount'] is! num || !(data['amount'] as num).isFinite)) ||
        (data['category'] != null &&
            !ChatIntent.categoriesAllowed.contains(data['category'])) ||
        data['values'] is! Map) {
      throw const FormatException('Invalid financial fact.');
    }
    return FinancialConversationFact(
      id: data['id'] as String,
      operation: data['operation'] as String,
      metric: data['metric'] as String,
      period: data['period'] as String,
      status: data['status'] as String,
      amount: (data['amount'] as num?)?.toDouble(),
      category: data['category'] as String?,
      values: Map<String, Object?>.unmodifiable(
        Map<String, Object?>.from(data['values'] as Map),
      ),
    );
  }
}

/// Authenticated client for the Flask chat endpoint. Never logs credentials.
class ChatApiService {
  ChatApiService({
    required ChatTokenProvider getIdToken,
    http.Client? httpClient,
    String? baseUrl,
    this.timeout = const Duration(seconds: 35),
  }) : _getIdToken = getIdToken,
       _httpClient = httpClient,
       _endpoint = _buildChatEndpoint(
         baseUrl ??
             const String.fromEnvironment(
               'CHAT_API_BASE_URL',
               defaultValue: String.fromEnvironment(
                 'FINANCEAI_BACKEND_BASE_URL',
                 defaultValue: 'http://10.0.2.2:5000',
               ),
             ),
       );

  final ChatTokenProvider _getIdToken;
  final http.Client? _httpClient;
  final Uri? _endpoint;
  final Duration timeout;

  Future<ConversationReply> converseWithMemory(
    String message,
    ChatMessageMemory memory,
  ) async {
    final history = memory.messages;
    final revision = memory.revision;
    final result = await converse(message, history: history);
    if (memory.revision == revision) {
      // Keep financial references useful without retaining amounts in history.
      final contextReply = result.mode == 'financial_facts'
          ? _financialMemoryReference(result.facts)
          : result.reply;
      memory.rememberExchange(message, contextReply);
    }
    return result;
  }

  String _financialMemoryReference(List<FinancialConversationFact> facts) {
    final first = facts.first;
    final highest = facts.where((fact) => fact.metric == 'highest_spending');
    final category = first.category;
    final safeCategory = ChatIntent.categoriesAllowed.contains(category)
        ? category
        : null;
    final top =
        highest.isNotEmpty &&
            ChatIntent.categoriesAllowed.contains(highest.first.category)
        ? highest.first.category
        : null;
    final topic = switch (first.operation) {
      'get_spending_summary' => 'spending summary',
      'get_category_spending' || 'compare_spending' =>
        safeCategory == null ? 'spending' : '$safeCategory spending',
      'get_budget_status' =>
        safeCategory == null ? 'budgets' : '$safeCategory budget',
      'get_savings_progress' => 'savings progress',
      'get_income_summary' => 'income and cash flow',
      _ => 'financial summary',
    };
    final detail = first.operation == 'get_spending_summary' && top != null
        ? ' The highest category was $top.'
        : '';
    return 'I checked your $topic in ${first.period}.$detail';
  }

  /// Unified authenticated conversation. Financial facts are calculated by Flask.
  Future<ConversationReply> converse(
    String message, {
    List<ConversationMessage> history = const [],
  }) async {
    final endpoint = _endpoint;
    if (endpoint == null) {
      throw const ChatApiException('Chat is temporarily unavailable. Please try again later.');
    }
    final token = await _authenticatedToken();
    final client = _httpClient ?? http.Client();
    try {
      final response = await client
          .post(
            endpoint.resolve('/api/v1/chat/conversation'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'message': message,
              'history': history.map((item) => item.toJson()).toList(),
            }),
          )
          .timeout(timeout);
      if (response.statusCode != 200) {
        final id = response.headers['x-request-id'];
        throw ChatApiException(
          _conversationError(response.statusCode, response.body),
          statusCode: response.statusCode,
          requestId: id != null && RegExp(r'^[a-f0-9]{32}$').hasMatch(id)
              ? id
              : null,
        );
      }
      final decoded = _decodeObject(response.body, response.statusCode);
      final reply = decoded['reply'];
      final mode = decoded['mode'];
      if (decoded['status'] != 'ok' ||
          reply is! String ||
          reply.trim().isEmpty ||
          reply.length > 12000 ||
          RegExp(
            r'^\s*[\{\[]|```\s*json|\b(?:get_spending_summary|get_category_spending|compare_spending|get_budget_status|get_savings_progress|get_income_summary)\b',
            caseSensitive: false,
          ).hasMatch(reply) ||
          !{
            'conversation',
            'financial_data_required',
            'financial_facts',
          }.contains(mode)) {
        throw const FormatException('Invalid conversation response.');
      }
      final facts = <FinancialConversationFact>[];
      if (mode == 'financial_facts') {
        final raw = decoded['facts'];
        if (raw is! List || raw.isEmpty || raw.length > 25) {
          throw const FormatException('Invalid financial facts.');
        }
        facts.addAll(raw.map(FinancialConversationFact.parse));
        if (facts.map((fact) => fact.id).toSet().length != facts.length) {
          throw const FormatException('Duplicate financial facts.');
        }
      } else if (decoded.containsKey('facts')) {
        throw const FormatException('Unexpected financial facts.');
      }
      return ConversationReply(
        reply.trim(),
        mode as String,
        facts: List.unmodifiable(facts),
        generationStatus:
            decoded['generation_status'] is String &&
                {
                  'generated',
                  'fallback',
                  'not_needed',
                }.contains(decoded['generation_status'])
            ? decoded['generation_status'] as String
            : null,
      );
    } on TimeoutException {
      throw const ChatApiException(
        'The conversation timed out.',
        statusCode: 504,
      );
    } on http.ClientException {
      throw const ChatApiException(
        'The conversation service is unavailable.',
        statusCode: 502,
      );
    } on FormatException {
      throw const ChatApiException(
        'Invalid conversation response.',
        statusCode: 502,
      );
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  String _conversationError(int status, String body) {
    String? code;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['code'] is String) {
        code = decoded['code'] as String;
      }
    } on FormatException {
      // A proxy may return HTML. Never display its response body.
    }
    if (code == 'FINANCIAL_DATA_UNAVAILABLE') {
      return 'Your financial data is temporarily unavailable. Please try again later.';
    }
    return switch (status) {
      400 || 413 || 422 => 'Please rephrase your question and try again.',
      401 => 'Your sign-in may have expired. Please sign in again.',
      403 => 'You do not have permission to make this request.',
      429 => 'Too many requests. Please wait a moment and try again.',
      504 => 'The assistant took too long to respond. Please try again.',
      _ => 'The assistant is temporarily unavailable. Please try again.',
    };
  }

  Future<String> explain(Future<Map<String, Object?>> Function() load) async {
    final endpoint = _endpoint;
    if (endpoint == null) {
      throw const ChatApiException('Chat is temporarily unavailable. Please try again later.');
    }
    final token = await _authenticatedToken();
    final body = await load();
    final client = _httpClient ?? http.Client();
    try {
      final response = await client
          .post(
            endpoint.resolve('/api/v1/chat/explain'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(body),
          )
          .timeout(timeout);
      final decoded = _decodeObject(response.body, response.statusCode);
      final reply = decoded['reply'];
      if (response.statusCode == 200 &&
          reply is String &&
          reply.trim().isNotEmpty) {
        return reply.trim();
      }
      throw ChatApiException(
        _errorMessage(response.statusCode, decoded),
        statusCode: response.statusCode,
      );
    } on TimeoutException {
      throw const ChatApiException(
        'The explanation timed out. Please try again.',
        statusCode: 504,
      );
    } on http.ClientException {
      throw const ChatApiException(
        'The explanation service is unavailable.',
        statusCode: 502,
      );
    } on FormatException {
      throw const ChatApiException(
        'The explanation response was invalid.',
        statusCode: 502,
      );
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  Future<ChatIntent> interpretIntent(
    String message,
    Map<String, Object?>? context, {
    DateTime? reference,
  }) async {
    final now = reference ?? DateTime.now();
    final endpoint = _endpoint;
    if (endpoint == null) {
      throw const ChatApiException(
        'Chat is temporarily unavailable. Please try again later.',
      );
    }
    final token = await _authenticatedToken();
    final client = _httpClient ?? http.Client();
    try {
      final response = await client
          .post(
            endpoint.resolve('/api/v1/chat/intent'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'message': message,
              'context': context,
              'reference_date': FinancialMonth.zonedReference(now),
            }),
          )
          .timeout(timeout);
      final decoded = _decodeObject(response.body, response.statusCode);
      if (response.statusCode != 200) {
        throw ChatApiException(
          _errorMessage(response.statusCode, decoded),
          statusCode: response.statusCode,
        );
      }
      return ChatIntent.parse(
        decoded['intent'],
        reference: now,
      ).normalized(now);
    } on TimeoutException {
      throw const ChatApiException(
        'Intent interpretation timed out.',
        statusCode: 504,
      );
    } on http.ClientException {
      throw const ChatApiException(
        'Could not connect to Flask.',
        statusCode: 502,
      );
    } on FormatException {
      throw const ChatApiException('Invalid intent response.', statusCode: 502);
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  Future<String> sendMessage(
    String message, {
    Map<String, Object?>? summary,
    ChatSummaryProvider? loadSummary,
  }) async {
    final endpoint = _endpoint;
    if (endpoint == null) {
      throw const ChatApiException(
        'Chat is temporarily unavailable. Please try again later.',
      );
    }
    final token = await _authenticatedToken();
    // Authenticate before reading any Firebase-scoped financial data.
    if (loadSummary != null) summary = await loadSummary();

    final client = _httpClient ?? http.Client();
    try {
      final body = <String, Object?>{'message': message};
      if (summary != null) body['summary'] = summary;
      final response = await client
          .post(
            endpoint,
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(body),
          )
          .timeout(timeout);
      final decoded = _decodeObject(response.body, response.statusCode);
      if (response.statusCode == 200) {
        final reply = decoded['reply'];
        if (reply is String && reply.trim().isNotEmpty) return reply.trim();
        throw const ChatApiException(
          'The assistant returned an invalid response.',
          statusCode: 200,
        );
      }
      throw ChatApiException(
        _errorMessage(response.statusCode, decoded),
        statusCode: response.statusCode,
      );
    } on TimeoutException {
      throw const ChatApiException(
        'The request timed out. Please check the backend and retry.',
      );
    } on http.ClientException {
      throw const ChatApiException(
        'Chat is temporarily unavailable. Please try again later.',
      );
    } on FormatException {
      throw const ChatApiException('The backend returned an invalid response.');
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  /// Local deterministic operations must authenticate before loading summaries.
  Future<T> loadAuthenticated<T>(Future<T> Function() load) async {
    await _authenticatedToken();
    return load();
  }

  Future<String> _authenticatedToken() async {
    String? token;
    try {
      token = await _getIdToken();
    } catch (_) {
      throw const ChatApiException(
        'Could not get your sign-in token. Please sign in again.',
        statusCode: 401,
      );
    }
    if (token == null || token.trim().isEmpty) {
      throw const ChatApiException(
        'No signed-in user was found. Please sign in and try again.',
        statusCode: 401,
      );
    }
    return token;
  }

  Map<String, dynamic> _decodeObject(String body, int statusCode) {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      throw ChatApiException(
        'The backend returned an invalid response.',
        statusCode: statusCode,
      );
    }
    return decoded;
  }

  String _errorMessage(int statusCode, Map<String, dynamic> body) {
    final detail = body['message'];
    if (detail is String && detail.trim().isNotEmpty) return detail.trim();
    return switch (statusCode) {
      400 => 'The message could not be processed. Please check it and retry.',
      401 => 'Your sign-in has expired. Please sign in again.',
      429 => 'Too many requests. Please wait a moment and retry.',
      502 => 'The AI service is temporarily unavailable. Please retry.',
      503 =>
        'Chat is temporarily unavailable. Please try again later.',
      504 => 'The AI service timed out. Please retry.',
      _ => 'The request failed (HTTP $statusCode). Please retry.',
    };
  }
}

Uri? _buildChatEndpoint(String baseUrl) {
  final base = parseBackendBaseUrl(baseUrl);
  return base?.resolve('/api/v1/chat');
}
