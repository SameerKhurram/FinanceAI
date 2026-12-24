import 'package:flutter/material.dart';

class ExpenseCategory {
  const ExpenseCategory({
    required this.name,
    required this.icon,
    required this.color,
  });

  final String name;
  final IconData icon;
  final Color color;
}

class ExpenseCategories {
  static const uncategorized = 'Uncategorized';

  static const List<ExpenseCategory> all = [
    ExpenseCategory(
      name: 'Food',
      icon: Icons.fastfood,
      color: Color(0xFF00BFA5),
    ),
    ExpenseCategory(
      name: 'Travel',
      icon: Icons.directions_car,
      color: Color(0xFF2196F3),
    ),
    ExpenseCategory(
      name: 'Shopping',
      icon: Icons.shopping_bag,
      color: Colors.redAccent,
    ),
    ExpenseCategory(
      name: 'Bills',
      icon: Icons.receipt_long,
      color: Colors.orange,
    ),
    ExpenseCategory(
      name: 'Health',
      icon: Icons.favorite,
      color: Color(0xFFE91E63),
    ),
    ExpenseCategory(
      name: 'Education',
      icon: Icons.school,
      color: Color(0xFF7E57C2),
    ),
    ExpenseCategory(
      name: 'Entertainment',
      icon: Icons.movie,
      color: Color(0xFF26A69A),
    ),
    ExpenseCategory(
      name: 'Transfer',
      icon: Icons.swap_horiz,
      color: Color(0xFF607D8B),
    ),
    ExpenseCategory(
      name: 'Other',
      icon: Icons.category,
      color: Color(0xFF90A4AE),
    ),
    ExpenseCategory(
      name: uncategorized,
      icon: Icons.help_outline,
      color: Color(0xFFBDBDBD),
    ),
  ];

  static const selectableNames = [
    'Food',
    'Travel',
    'Shopping',
    'Bills',
    'Health',
    'Entertainment',
    'Other',
  ];

  static ExpenseCategory byName(String name) {
    return all.firstWhere(
      (category) => category.name.toLowerCase() == name.toLowerCase(),
      orElse: () => all.last,
    );
  }

  static String normalize(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return uncategorized;
    }

    final needle = raw.trim().toLowerCase();
    for (final category in all) {
      if (category.name.toLowerCase() == needle) {
        return category.name;
      }
    }
    return uncategorized;
  }
}
