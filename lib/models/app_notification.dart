import 'package:cloud_firestore/cloud_firestore.dart';

enum NotificationCategory { expense, budget, goal, unusualSpending }

enum NotificationEventType {
  expenseRecorded,
  budget80,
  budget100,
  budgetExceeded,
  goalDue,
  unusualSpending,
}

class AppNotification {
  AppNotification({
    required this.id,
    required this.category,
    required this.eventType,
    required this.title,
    required this.body,
    required this.createdAt,
    required this.deduplicationKey,
    this.readAt,
    Map<String, String>? context,
  }) : context = context == null ? null : Map.unmodifiable(context) {
    _validate();
  }

  final String id;
  final NotificationCategory category;
  final NotificationEventType eventType;
  final String title;
  final String body;
  final DateTime createdAt;
  final DateTime? readAt;
  final String deduplicationKey;
  final Map<String, String>? context;

  static String documentIdForKey(String key) {
    if (key.trim().isEmpty || key.length > 120) {
      throw const FormatException('Invalid notification deduplication key.');
    }
    final id = Uri.encodeComponent(key);
    if (id.length > 1500) {
      throw const FormatException(
        'Notification deduplication key is too long.',
      );
    }
    return id;
  }

  AppNotification copyWith({DateTime? readAt}) => AppNotification(
    id: id,
    category: category,
    eventType: eventType,
    title: title,
    body: body,
    createdAt: createdAt,
    deduplicationKey: deduplicationKey,
    readAt: readAt ?? this.readAt,
    context: context,
  );

  factory AppNotification.fromMap(String id, Map<String, dynamic> data) {
    if (data['notificationId'] != id) {
      throw const FormatException(
        'Notification ID does not match its document.',
      );
    }
    final category = _categoryValue(data['category']);
    final eventType = _eventValue(data['eventType']);
    final createdAt = _date(data['createdAt'], 'createdAt');
    final rawReadAt = data['readAt'];
    final readAt = rawReadAt == null ? null : _date(rawReadAt, 'readAt');
    final rawContext = data['context'];
    Map<String, String>? context;
    if (rawContext != null) {
      if (rawContext is! Map ||
          rawContext.keys.any((key) => key is! String) ||
          rawContext.values.any((value) => value is! String)) {
        throw const FormatException('Invalid notification context.');
      }
      context = rawContext.cast<String, String>();
    }
    return AppNotification(
      id: id,
      category: category,
      eventType: eventType,
      title: _string(data['title'], 'title'),
      body: _string(data['body'], 'body'),
      createdAt: createdAt,
      readAt: readAt,
      deduplicationKey: _string(data['deduplicationKey'], 'deduplicationKey'),
      context: context,
    );
  }

  Map<String, dynamic> toMap() => {
    'notificationId': id,
    'category': _categoryName(category),
    'eventType': _eventName(eventType),
    'title': title,
    'body': body,
    'createdAt': Timestamp.fromDate(createdAt),
    'readAt': readAt == null ? null : Timestamp.fromDate(readAt!),
    'deduplicationKey': deduplicationKey,
    if (context != null) 'context': Map<String, String>.from(context!),
  };

  void _validate() {
    if (id.trim().isEmpty || id.length > 1500) {
      throw const FormatException('Invalid notification ID.');
    }
    if (title.trim().isEmpty || title.length > 120) {
      throw const FormatException('Invalid notification title.');
    }
    if (body.trim().isEmpty || body.length > 500) {
      throw const FormatException('Invalid notification body.');
    }
    if (deduplicationKey.trim().isEmpty || deduplicationKey.length > 200) {
      throw const FormatException('Invalid notification deduplication key.');
    }
    if (!_matchesCategory(category, eventType)) {
      throw const FormatException(
        'Notification category does not match event type.',
      );
    }
    if (context != null &&
        (context!.length > 5 ||
            context!.keys.any(
              (key) => !const {
                'transactionId',
                'budgetId',
                'period',
                'goalId',
              }.contains(key),
            ) ||
            context!.values.any((value) => value.length > 200))) {
      throw const FormatException('Invalid notification context.');
    }
  }

  static bool _matchesCategory(
    NotificationCategory category,
    NotificationEventType event,
  ) => switch (event) {
    NotificationEventType.expenseRecorded =>
      category == NotificationCategory.expense,
    NotificationEventType.budget80 ||
    NotificationEventType.budget100 ||
    NotificationEventType.budgetExceeded =>
      category == NotificationCategory.budget,
    NotificationEventType.goalDue => category == NotificationCategory.goal,
    NotificationEventType.unusualSpending =>
      category == NotificationCategory.unusualSpending,
  };

  static String _categoryName(NotificationCategory value) => switch (value) {
    NotificationCategory.expense => 'expense',
    NotificationCategory.budget => 'budget',
    NotificationCategory.goal => 'goal',
    NotificationCategory.unusualSpending => 'unusual_spending',
  };

  static String _eventName(NotificationEventType value) => switch (value) {
    NotificationEventType.expenseRecorded => 'expense_recorded',
    NotificationEventType.budget80 => 'budget_80',
    NotificationEventType.budget100 => 'budget_100',
    NotificationEventType.budgetExceeded => 'budget_exceeded',
    NotificationEventType.goalDue => 'goal_due',
    NotificationEventType.unusualSpending => 'unusual_spending',
  };

  static NotificationCategory _categoryValue(Object? value) => switch (value) {
    'expense' => NotificationCategory.expense,
    'budget' => NotificationCategory.budget,
    'goal' => NotificationCategory.goal,
    'unusual_spending' => NotificationCategory.unusualSpending,
    _ => throw const FormatException('Invalid notification category.'),
  };

  static NotificationEventType _eventValue(Object? value) => switch (value) {
    'expense_recorded' => NotificationEventType.expenseRecorded,
    'budget_80' => NotificationEventType.budget80,
    'budget_100' => NotificationEventType.budget100,
    'budget_exceeded' => NotificationEventType.budgetExceeded,
    'goal_due' => NotificationEventType.goalDue,
    'unusual_spending' => NotificationEventType.unusualSpending,
    _ => throw const FormatException('Invalid notification event type.'),
  };

  static String _string(Object? value, String field) {
    if (value is String) return value;
    throw FormatException('Invalid notification $field.');
  }

  static DateTime _date(Object? value, String field) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    throw FormatException('Invalid notification $field.');
  }
}
