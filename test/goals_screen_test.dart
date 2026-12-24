import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/financial_goal.dart';
import 'package:ai_finance_app/screens/add_edit_goal_screen.dart';
import 'package:ai_finance_app/screens/goals_screen.dart';
import 'package:ai_finance_app/services/goal_service.dart';

class _Firestore extends Fake implements FirebaseFirestore {}

class _Auth extends Fake implements FirebaseAuth {}

class _Goals extends GoalService {
  _Goals() : super(firestore: _Firestore(), firebaseAuth: _Auth());
  FinancialGoal? created, updated;
  String? deleted;
  @override
  Future<String> createGoal(FinancialGoal goal) async {
    created = goal;
    return 'new-id';
  }

  @override
  Future<void> updateGoal(FinancialGoal goal) async {
    updated = goal;
  }

  @override
  Future<void> deleteGoal(String id) async {
    deleted = id;
  }
}

FinancialGoal _goal({
  String id = 'g1',
  String name = 'Japan trip',
  double saved = 250,
}) => FinancialGoal(
  id: id,
  name: name,
  category: 'Travel',
  targetAmount: 1000,
  initialSavedAmount: saved,
  targetDate: DateTime(2027, 1, 5),
  createdAt: DateTime(2026, 1, 1),
);

void main() {
  testWidgets('active goal card shows calendar-based due reminder', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: GoalsScreen(
          goalsStream: Stream.value([_goal()]),
          initialDate: DateTime(2026, 12, 31, 23, 30),
          contributionsForGoal: (_) => Stream.value(const []),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('5 days left'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
  });
  testWidgets('loading state appears while goals are pending', (tester) async {
    final controller = StreamController<List<FinancialGoal>>();
    await tester.pumpWidget(
      MaterialApp(home: GoalsScreen(goalsStream: controller.stream)),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    controller.close();
  });

  testWidgets('empty stream shows empty state', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: GoalsScreen(goalsStream: Stream.value([]))),
    );
    await tester.pumpAndSettle();
    expect(find.text('No goals yet'), findsOneWidget);
  });

  testWidgets('populated stream shows goal with derived values', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: GoalsScreen(goalsStream: Stream.value([_goal()]))),
    );
    await tester.pumpAndSettle();
    expect(find.text('Japan trip'), findsOneWidget);
    expect(find.text('Travel'), findsOneWidget);
    expect(find.text('PKR 1,000'), findsOneWidget);
    expect(find.text('PKR 250'), findsOneWidget);
    expect(find.text('PKR 750'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('25% saved'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      .25,
    );
  });

  testWidgets('existing goal with no contributions displays initial savings', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: GoalsScreen(
          goalsStream: Stream.value([_goal(saved: 250)]),
          contributionsForGoal: (_) => Stream.value(const []),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('PKR 250'), findsOneWidget);
    expect(find.text('Unable to load contributions.'), findsNothing);
    expect(find.textContaining('FormatException'), findsNothing);
  });

  testWidgets('empty-state add opens create form and saves goal', (
    tester,
  ) async {
    final service = _Goals();
    await tester.pumpWidget(
      MaterialApp(
        home: GoalsScreen(
          goalService: service,
          goalsStream: Stream.value([]),
          initialDate: DateTime(2026, 11, 7),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Goal'));
    await tester.pumpAndSettle();
    expect(find.byType(AddEditGoalScreen), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0), 'New goal');
    await tester.enterText(find.byType(TextFormField).at(1), '5000');
    await tester.tap(find.text('Select date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Create Goal'));
    await tester.tap(find.text('Create Goal'));
    await tester.pumpAndSettle();
    expect(service.created?.name, 'New goal');
    expect(service.created?.initialSavedAmount, 0);
    expect(service.created?.targetAmount, 5000);
  });

  testWidgets(
    'edit initializes values and allows an existing overdue goal date',
    (tester) async {
      final service = _Goals();
      final old = _goal().copyWithForTest(targetDate: DateTime(2026, 1, 1));
      await tester.pumpWidget(
        MaterialApp(
          home: AddEditGoalScreen(
            goalService: service,
            existingGoal: old,
            initialDate: DateTime(2026, 11, 7),
          ),
        ),
      );
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).at(0))
            .controller!
            .text,
        'Japan trip',
      );
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).at(1))
            .controller!
            .text,
        '1000.0',
      );
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).at(2))
            .controller!
            .text,
        '250.0',
      );
      await tester.enterText(find.byType(TextFormField).at(0), 'Updated trip');
      tester.testTextInput.hide();
      await tester.ensureVisible(find.text('Save Changes'));
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();
      expect(service.updated?.name, 'Updated trip');
      expect(service.updated?.targetDate, DateTime(2026, 1, 1));
      expect(service.updated?.createdAt, old.createdAt);
    },
  );

  testWidgets('delete action requires confirmation then calls service', (
    tester,
  ) async {
    final service = _Goals();
    await tester.pumpWidget(
      MaterialApp(
        home: GoalsScreen(
          goalService: service,
          goalsStream: Stream.value([_goal()]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Goal actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(find.text('Delete goal?'), findsOneWidget);
    expect(service.deleted, isNull);
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(service.deleted, 'g1');
  });
}

extension on FinancialGoal {
  FinancialGoal copyWithForTest({DateTime? targetDate}) => FinancialGoal(
    id: id,
    name: name,
    category: category,
    targetAmount: targetAmount,
    initialSavedAmount: initialSavedAmount,
    targetDate: targetDate ?? this.targetDate,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}
