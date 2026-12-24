import 'package:flutter/material.dart';

import 'home_screen.dart';
import 'transaction_hub_screen.dart';
import 'goals_screen.dart';
import 'ai_chat_screen.dart';
import 'investments_screen.dart';
import 'alerts_screen.dart';
import 'budget_screen.dart';
import '../services/budget_alert_evaluator.dart';
import '../services/goal_reminder_evaluator.dart';
import '../services/notification_service.dart';
import '../theme/finance_theme.dart';

class MainNavigation extends StatefulWidget {
  const MainNavigation({super.key, this.otherScreens});

  // Allows navigation tests to exercise the tab bar without initializing
  // Firebase. Order is Home, Budget, Goals, AI Chat, Invest, Alerts.
  @visibleForTesting
  final List<Widget>? otherScreens;

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> {
  int _currentIndex = 0;

  late final List<Widget> _screens = widget.otherScreens ?? [
    HomeScreen(onAlertsPressed: () => setState(() => _currentIndex = 6)),
    BudgetScreen(
      budgetAlertEvaluator: BudgetAlertEvaluator(
        notificationService: NotificationService(),
      ),
    ),
    GoalsScreen(
      goalReminderEvaluator: GoalReminderEvaluator(
        notificationService: NotificationService(),
      ),
    ),
    const AiChatScreen(),
    const InvestmentsScreen(),
    const AlertsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: [
          _screens.first,
          TransactionHubScreen(active: _currentIndex == 1),
          ..._screens.skip(1),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: (index) {
          setState(() {
            _currentIndex = index;
          });
        },
        type: BottomNavigationBarType.fixed,
        backgroundColor: Colors.white,
        selectedItemColor: FinanceTheme.readablePrimary,
        unselectedItemColor: Colors.grey,
        showUnselectedLabels: true,
        selectedLabelStyle: const TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: 12,
        ),
        unselectedLabelStyle: const TextStyle(fontSize: 12),
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.home_outlined),
            activeIcon: Icon(Icons.home),
            label: 'Home',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.receipt_long_outlined),
            activeIcon: Icon(Icons.receipt_long),
            label: 'Add',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.account_balance_wallet_outlined),
            activeIcon: Icon(Icons.account_balance_wallet),
            label: 'Budget',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.track_changes_outlined),
            activeIcon: Icon(Icons.track_changes),
            label: 'Goals',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.chat_bubble_outline),
            activeIcon: Icon(Icons.chat_bubble),
            label: 'AI Chat',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.show_chart),
            label: 'Invest',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.notifications_none),
            activeIcon: Icon(Icons.notifications),
            label: 'Alerts',
          ),
        ],
      ),
    );
  }
}
