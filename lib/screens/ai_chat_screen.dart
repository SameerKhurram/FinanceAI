import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';

import '../services/chat_api_service.dart';
import '../services/chat_message_memory.dart';

class AiChatScreen extends StatefulWidget {
  const AiChatScreen({
    super.key,
    this.chatService,
    this.accountChanges,
    this.messageMemory,
  });

  final ChatApiService? chatService;
  final Stream<String?>? accountChanges;
  final ChatMessageMemory? messageMemory;

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen> {
  static const _teal = Color(0xFF00BFA5);
  static const _suggestions = [
    'Track my budget',
    'Analyze expenses',
    'How much did I spend this month?',
    'What is an emergency fund?',
    'Check my savings goal',
  ];

  final _input = TextEditingController();
  final _scrollController = ScrollController();
  final List<_ChatMessage> _messages = [];
  late final ChatApiService _chatService;
  bool _sending = false;
  late final ChatMessageMemory _messageMemory;
  StreamSubscription<String?>? _accountSubscription;
  String? _accountId;
  bool _hasAccountEvent = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _messageMemory = widget.messageMemory ?? ChatMessageMemory();
    final changes =
        widget.accountChanges ??
        (widget.chatService == null
            ? FirebaseAuth.instance.authStateChanges().map((user) => user?.uid)
            : null);
    _accountSubscription = changes?.listen(_onAccountChanged);
    _chatService =
        widget.chatService ??
        ChatApiService(
          getIdToken: () async {
            final auth = FirebaseAuth.instance;
            final user = auth.currentUser;
            if (user == null) return null;
            final token = await user.getIdToken();
            return auth.currentUser?.uid == user.uid ? token : null;
          },
        );
  }

  @override
  void dispose() {
    _generation++;
    _accountSubscription?.cancel();
    _messageMemory.clear();
    _input.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onAccountChanged(String? id) {
    if (!mounted) return;
    if (!_hasAccountEvent || _accountId != id || id == null) {
      _generation++;
      _messageMemory.clear();
      setState(() {
        _input.clear();
        _messages.clear();
        _sending = false;
      });
    }
    _hasAccountEvent = true;
    _accountId = id;
  }

  Future<void> _sendInput() async {
    final question = _input.text.trim();
    if (question.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please enter a message.')));
      return;
    }
    _input.clear();
    await _sendQuestion(question);
  }

  Future<void> _sendQuestion(String question, {bool retry = false}) async {
    if (_sending) return;
    if (!ChatMessageMemory.isSafeText(question)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please ask without including credentials or transaction details.',
          ),
        ),
      );
      return;
    }
    final generation = _generation;
    setState(() {
      _sending = true;
      // Only the latest failed request can be retried.
      for (var i = 0; i < _messages.length; i++) {
        final message = _messages[i];
        if (message.retryQuestion != null) {
          if (retry && message.retryQuestion == question) {
            _messages.removeAt(i--);
          } else {
            _messages[i] = _ChatMessage.assistant(message.text);
          }
        }
      }
      if (!retry) _messages.add(_ChatMessage.user(question));
    });
    _scrollToBottom();
    try {
      final reply = await _chatService.converseWithMemory(
        question,
        _messageMemory,
      );
      if (!mounted || generation != _generation) return;
      final text = reply.reply
          .replaceAllMapped(
            RegExp(r'\*\*(.*?)\*\*', dotAll: true),
            (m) => m[1]!,
          )
          .replaceAllMapped(RegExp(r'__(.*?)__', dotAll: true), (m) => m[1]!)
          .replaceAllMapped(RegExp(r'`([^`]*)`'), (m) => m[1]!);
      setState(
        () => _messages.add(
          _ChatMessage.assistant(
            reply.generationStatus == 'fallback'
                ? '$text\n\nYour verified figures are shown above. Additional explanation is temporarily unavailable.'
                : text,
          ),
        ),
      );
    } on ChatApiException catch (error) {
      if (!mounted || generation != _generation) return;
      final retryable = error.statusCode != 401 && error.statusCode != 403;
      setState(
        () => _messages.add(
          _ChatMessage.assistant(
            error.requestId == null
                ? error.message
                : '${error.message}\nReference: ${error.requestId}',
            retryQuestion: retryable ? question : null,
          ),
        ),
      );
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(
        () => _messages.add(
          _ChatMessage.assistant(
            'Could not reach the chat service. Please try again.',
            retryQuestion: question,
          ),
        ),
      );
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _sending = false);
        _scrollToBottom();
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: FinanceGradientAppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.maybePop(context),
        ),
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              const CircleAvatar(
                backgroundColor: _teal,
                radius: 17,
                child: Icon(Icons.smart_toy, color: Colors.white, size: 17),
              ),
              const SizedBox(width: 10),
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'AI Assistant',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    'Supports English and Urdu',
                    style: TextStyle(color: Colors.white, fontSize: 10),
                  ),
                ],
              ),
            ],
          )
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty
                ? _buildWelcome()
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(16),
                    itemCount: _messages.length + (_sending ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == _messages.length) return _buildLoading();
                      final message = _messages[index];
                      return _buildMessage(message);
                    },
                  ),
          ),
          _buildComposer(),
        ],
      ),
    );
  }

  Widget _buildWelcome() => ListView(
    padding: const EdgeInsets.all(20),
    children: const [
      SizedBox(height: 30),
      CircleAvatar(
        radius: 30,
        backgroundColor: _teal,
        child: Icon(Icons.smart_toy, color: Colors.white, size: 30),
      ),
      SizedBox(height: 18),
      Text(
        'Hello! I’m your FinanceAI assistant. Ask a finance question to get started.',
        textAlign: TextAlign.center,
        style: TextStyle(color: Color(0xFF1E293B), fontSize: 16),
      ),
    ],
  );

  Widget _buildComposer() => Container(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
    decoration: BoxDecoration(
      color: Colors.white,
      boxShadow: [
        BoxShadow(
          color: Colors.grey.withValues(alpha: 0.1),
          blurRadius: 10,
          offset: const Offset(0, -5),
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Quick Questions',
          style: TextStyle(
            color: Colors.grey,
            fontSize: 12,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 7),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: _suggestions
                .map(
                  (question) => Padding(
                    padding: const EdgeInsets.only(right: 7),
                    child: ActionChip(
                      label: Text(
                        question,
                        style: const TextStyle(fontSize: 11),
                      ),
                      onPressed: _sending
                          ? null
                          : () => _sendQuestion(question),
                    ),
                  ),
                )
                .toList(),
          ),
        ),
        const SizedBox(height: 9),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _input,
                enabled: !_sending,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _sendInput(),
                decoration: InputDecoration(
                  hintText: 'Type your message...',
                  filled: true,
                  fillColor: const Color(0xFFF1F5F9),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 17,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            CircleAvatar(
              backgroundColor: _sending ? Colors.grey : _teal,
              radius: 23,
              child: IconButton(
                tooltip: 'Send message',
                icon: const Icon(Icons.send, color: Colors.white, size: 19),
                onPressed: _sending ? null : _sendInput,
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _buildMessage(_ChatMessage message) {
    if (message.isUser) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Flexible(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(colors: [_teal, Color(0xFF2196F3)]),
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(16),
                    bottomLeft: Radius.circular(16),
                    bottomRight: Radius.circular(16),
                  ),
                ),
                child: Text(
                  message.text,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
              ),
            ),
            const SizedBox(width: 8),
            const CircleAvatar(
              radius: 12,
              backgroundColor: Colors.grey,
              child: Icon(Icons.person, color: Colors.white, size: 16),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CircleAvatar(
            radius: 15,
            backgroundColor: _teal,
            child: Icon(Icons.smart_toy, color: Colors.white, size: 15),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message.text,
                    style: const TextStyle(
                      color: Color(0xFF1E293B),
                      fontSize: 14,
                    ),
                  ),
                  if (message.retryQuestion != null) ...[
                    const SizedBox(height: 6),
                    TextButton.icon(
                      onPressed: _sending
                          ? null
                          : () => _sendQuestion(
                              message.retryQuestion!,
                              retry: true,
                            ),
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Retry'),
                      style: TextButton.styleFrom(
                        foregroundColor: _teal,
                        padding: EdgeInsets.zero,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoading() => const Padding(
    padding: EdgeInsets.only(left: 38, bottom: 14),
    child: Align(
      alignment: Alignment.centerLeft,
      child: SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    ),
  );
}

class _ChatMessage {
  const _ChatMessage._(this.text, this.isUser, {this.retryQuestion});
  const _ChatMessage.user(String text) : this._(text, true);
  const _ChatMessage.assistant(String text, {String? retryQuestion})
    : this._(text, false, retryQuestion: retryQuestion);

  final String text;
  final bool isUser;
  final String? retryQuestion;
}
