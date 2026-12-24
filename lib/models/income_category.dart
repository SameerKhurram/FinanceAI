class IncomeCategories {
  static const legacyNames = <String>['Gift', 'Refund', 'Uncategorized'];

  static const selectableNames = <String>[
    'Salary',
    'Freelance',
    'Business',
    'Investment',
    'Bonus',
    'Other',
  ];

  static bool contains(String? name) => selectableNames.contains(name);

  static bool isLegacy(String? name) => legacyNames.contains(name);
}
