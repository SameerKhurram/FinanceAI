import 'dart:convert';

/// Ephemeral, account-scoped conversation text. No persistence is used.
class ConversationMessage {
  const ConversationMessage(this.role, this.content);

  final String role;
  final String content;

  Map<String, String> toJson() => {'role': role, 'content': content};
}

class ChatMessageMemory {
  ChatMessageMemory({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const lifetime = Duration(minutes: 15);
  static const maxMessageLength = 600;
  static const maxAssistantLength = 1200;
  static const maxHistoryBytes = 4800;
  static const maxMessages = 6;
  final DateTime Function() _now;
  final List<ConversationMessage> _messages = [];
  DateTime? _lastActivity;
  int _revision = 0;
  int get revision => _revision;

  // Exclude common credential, SMS and transaction formats. Arbitrary free
  // text cannot be perfectly classified.
  static bool isSafeText(String text) =>
      text.length <= maxMessageLength && _isSafeContent(text);

  static bool _isSafeContent(String text) {
    final withoutMonths = text.replaceAll(
      RegExp(r'\b20\d{2}-(?:0[1-9]|1[0-2])\b'),
      '',
    );
    if (text.isEmpty || withoutMonths.contains(RegExp(r'[\r\n]|\d{7,}'))) {
      return false;
    }
    if (RegExp(
      r'(?:میں نے|ہم نے|آپ نے|میرے|میرا|میری|آپ کا|آپ کی|'
      r'maine|hum ne|aap ne|mera|meri|mere|aap ka|aap ki).{0,80}'
      r'(?:خرچ|روپے|بجٹ|آمدنی|بچت|kharch|rupay|rupees|budget|income|bachat)'
      r'.{0,40}\d|\d.{0,40}(?:روپے|rupay|rupees)',
      caseSensitive: false,
    ).hasMatch(withoutMonths)) {
      return false;
    }
    final recordDetails = withoutMonths.split(RegExp(r'(?<=[.!?۔؟])\s+')).any((
      sentence,
    ) {
      final recordVerb = RegExp(
        r'\b(?:paid|spent|purchased|transaction|purchase)\b',
        caseSensitive: false,
      ).hasMatch(sentence);
      return recordVerb &&
          (RegExp(
                r'\b(?:rupees|pkr|hundred|thousand)\b|\d|'
                r'\b(?:zero|one|two|three|four|five|six|seven|eight|nine|ten|million|percent)\b',
                caseSensitive: false,
              ).hasMatch(sentence) ||
              RegExp(
                r'\b(?:i|we)\s+(?:paid|spent|purchased)\b.*\b(?:at|to|from|for)\b',
                caseSensitive: false,
              ).hasMatch(sentence));
    });
    if (recordDetails) {
      return false;
    }
    final personal = RegExp(
      r'\b(?:my|mine|our|ours)\b',
      caseSensitive: false,
    ).hasMatch(text);
    final finance = RegExp(
      r'\b(?:spending|expenses?|income|budget|savings|balance|money)\b',
      caseSensitive: false,
    ).hasMatch(text);
    if (personal &&
        finance &&
        RegExp(
          r'\b(?:pkr|rupees?|dollars?)\s*\d|[$£€₨]\s*\d',
          caseSensitive: false,
        ).hasMatch(withoutMonths)) {
      return false;
    }
    return !RegExp(
      r'\b(?:bearer|password|api[ _-]?key|token|otp|debited|credited|charged|'
      r'transaction alert|card ending|account ending|verification code)\b|https?://|'
      r'[\w.+-]+@[\w.-]+\.[a-z]+|\bgsk_[a-z0-9_]+|\beyJ[a-z0-9_-]+\.[a-z0-9_-]+\.',
      caseSensitive: false,
    ).hasMatch(text);
  }

  void clear() {
    _revision++;
    _messages.clear();
    _lastActivity = null;
  }

  void _expire() {
    final last = _lastActivity;
    if (last != null &&
        (_now().isBefore(last) || _now().difference(last) >= lifetime)) {
      clear();
    }
  }

  List<ConversationMessage> get messages {
    _expire();
    return List.unmodifiable(_messages);
  }

  /// Keep complete exchanges so the history starts with a user message.
  void rememberExchange(String user, String assistant) {
    _expire();
    user = user.trim();
    assistant = assistant.trim().replaceAll(RegExp(r'\s+'), ' ');
    // Examples may contain illustrative amounts in any supported language.
    // Keep the surrounding advice without retaining the amounts in history.
    assistant = assistant.replaceAll(
      RegExp(
        r'(?:\b(?:pkr|rs|rupees?|usd|dollars?)\b\.?\s*|[₹₨$£€]\s*)'
        r'\d[\d,٬.٫]*(?:\s*[kKmM])?|'
        r'\d[\d,٬.٫]*\s*(?:روپے|روپیہ|rupay|rupees?|dollars?)',
        caseSensitive: false,
      ),
      '[amount omitted]',
    );
    if (!isSafeText(user) || !_isSafeContent(assistant)) {
      clear();
      return;
    }
    if (assistant.length > maxAssistantLength) {
      // Bound history at a sentence boundary; the displayed reply is unchanged.
      final boundaries = RegExp(r'[.!?۔؟](?=\s|$)')
          .allMatches(assistant.substring(0, maxAssistantLength + 1))
          .where((match) => match.end <= maxAssistantLength);
      if (boundaries.isEmpty) return;
      assistant = assistant.substring(0, boundaries.last.end);
    }
    _messages.addAll([
      ConversationMessage('user', user),
      ConversationMessage('assistant', assistant),
    ]);
    while (_messages.length > maxMessages ||
        _messages.fold<int>(
              0,
              (sum, item) => sum + utf8.encode(item.content).length,
            ) >
            maxHistoryBytes) {
      _messages.removeRange(0, 2);
    }
    _lastActivity = _now();
  }
}
