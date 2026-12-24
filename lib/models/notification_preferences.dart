class NotificationPreferences {
  const NotificationPreferences({
    this.expenseNotifications = true,
    this.budgetNotifications = true,
    this.goalReminders = true,
    this.unusualSpendingAlerts = true,
  });

  final bool expenseNotifications;
  final bool budgetNotifications;
  final bool goalReminders;
  final bool unusualSpendingAlerts;

  NotificationPreferences copyWith({
    bool? expenseNotifications,
    bool? budgetNotifications,
    bool? goalReminders,
    bool? unusualSpendingAlerts,
  }) => NotificationPreferences(
    expenseNotifications: expenseNotifications ?? this.expenseNotifications,
    budgetNotifications: budgetNotifications ?? this.budgetNotifications,
    goalReminders: goalReminders ?? this.goalReminders,
    unusualSpendingAlerts: unusualSpendingAlerts ?? this.unusualSpendingAlerts,
  );

  factory NotificationPreferences.fromMap(Map<String, dynamic>? data) {
    if (data == null) return const NotificationPreferences();
    bool value(String key, bool fallback) {
      final item = data[key];
      if (item == null) return fallback;
      if (item is bool) return item;
      throw FormatException('Invalid notification preference: $key.');
    }

    return NotificationPreferences(
      expenseNotifications: value('expenseNotifications', true),
      budgetNotifications: value('budgetNotifications', true),
      goalReminders: value('goalReminders', true),
      unusualSpendingAlerts: value('unusualSpendingAlerts', true),
    );
  }

  Map<String, dynamic> toMap() => {
    'expenseNotifications': expenseNotifications,
    'budgetNotifications': budgetNotifications,
    'goalReminders': goalReminders,
    'unusualSpendingAlerts': unusualSpendingAlerts,
  };
}
