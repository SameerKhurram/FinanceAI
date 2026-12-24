import '../models/financial_goal.dart';

class GoalReminder {
  static int? daysRemaining(FinancialGoal goal, DateTime now) {
    if (goal.statusAt(now) != GoalStatus.active) return null;
    final today = DateTime.utc(now.year, now.month, now.day);
    final due = DateTime.utc(
      goal.targetDate.year,
      goal.targetDate.month,
      goal.targetDate.day,
    );
    final days = due.difference(today).inDays;
    if (days > 30) return null;
    return days;
  }

  static String? message(FinancialGoal goal, DateTime now) {
    final days = daysRemaining(goal, now);
    if (days == null) return null;
    if (days == 0) return 'Due today';
    if (days <= 7) return '$days ${days == 1 ? 'day' : 'days'} left';
    return 'Due in $days days';
  }
}
