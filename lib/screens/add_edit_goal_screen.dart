import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';
import 'package:intl/intl.dart';
import '../models/financial_goal.dart';
import '../services/goal_service.dart';
import '../utils/goal_validator.dart';
import '../utils/money_input_formatter.dart';
import '../widgets/finance_form_controls.dart';

class AddEditGoalScreen extends StatefulWidget {
  const AddEditGoalScreen({
    super.key,
    this.goalService,
    this.existingGoal,
    this.initialDate,
  });
  final GoalService? goalService;
  final FinancialGoal? existingGoal;
  final DateTime? initialDate;
  @override
  State<AddEditGoalScreen> createState() => _AddEditGoalScreenState();
}

class _AddEditGoalScreenState extends State<AddEditGoalScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name, _target, _saved;
  late DateTime? _date;
  late String? _category;
  bool _targetDateChanged = false;
  bool _saving = false;
  bool get _editing => widget.existingGoal != null;
  @override
  void initState() {
    super.initState();
    final g = widget.existingGoal;
    _name = TextEditingController(text: g?.name ?? '');
    _target = TextEditingController(text: g?.targetAmount.toString() ?? '');
    _saved = TextEditingController(
      text: g?.initialSavedAmount.toString() ?? '',
    );
    _date = g?.targetDate;
    _category = g?.category;
  }

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    _saved.dispose();
    super.dispose();
  }

  Future<void> _selectDate() async {
    final today = widget.initialDate ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? today,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() {
        _targetDateChanged = true;
        _date = picked;
      });
    }
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    final dateError = GoalValidator.validateTargetDate(
      _date,
      today: widget.initialDate ?? DateTime.now(),
      creating: !_editing || _targetDateChanged,
    );
    if (dateError != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(dateError)));
      return;
    }
    final old = widget.existingGoal;
    final goal = FinancialGoal(
      id: old?.id ?? '',
      name: _name.text.trim(),
      category: _category,
      targetAmount: GoalValidator.parseAmount(_target.text),
      initialSavedAmount: _saved.text.trim().isEmpty
          ? 0
          : GoalValidator.parseAmount(_saved.text),
      targetDate: _date!,
      createdAt: old?.createdAt,
      updatedAt: DateTime.now(),
    );
    setState(() => _saving = true);
    try {
      final service = widget.goalService ?? GoalService();
      if (_editing) {
        await service.updateGoal(goal);
      } else {
        await service.createGoal(goal);
      }
      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is GoalServiceException
                  ? error.message
                  : 'Unable to save this goal. Please try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Scaffold(
      appBar: FinanceGradientAppBar(title: Text(_editing ? 'Edit Goal' : 'Add Goal')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Goal name'),
              const SizedBox(height: 8),
              _field(
                TextFormField(
                  controller: _name,
                  enabled: !_saving,
                  decoration: financeInputDecoration(
                    hintText: 'Enter goal name',
                  ),
                  validator: GoalValidator.validateName,
                  textCapitalization: TextCapitalization.sentences,
                ),
              ),
              const SizedBox(height: 20),
              const Text('Category (optional)'),
              const SizedBox(height: 8),
              _field(
                DropdownButtonFormField<String>(
                  initialValue: _category,
                  isExpanded: true,
                  decoration: financeInputDecoration(
                    hintText: 'Choose a category',
                  ),
                  items: [
                    const DropdownMenuItem<String>(
                      value: null,
                      child: Text('No category'),
                    ),
                    ...FinancialGoal.categories.map(
                      (c) => DropdownMenuItem(value: c, child: Text(c)),
                    ),
                  ],
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _category = v),
                ),
              ),
              const SizedBox(height: 20),
              const Text('Target amount (PKR)'),
              const SizedBox(height: 8),
              _field(
                TextFormField(
                  controller: _target,
                  enabled: !_saving,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: const [MoneyInputFormatter()],
                  decoration: financeInputDecoration(
                    hintText: 'Enter target amount',
                  ),
                  validator: (v) =>
                      GoalValidator.validateAmount(v, allowZero: false),
                ),
              ),
              const SizedBox(height: 20),
              const Text('Already saved (PKR)'),
              const SizedBox(height: 8),
              _field(
                TextFormField(
                  controller: _saved,
                  enabled: !_saving,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: const [MoneyInputFormatter()],
                  decoration: financeInputDecoration(
                    hintText: 'Enter saved amount',
                  ),
                  validator: (v) => v == null || v.trim().isEmpty
                      ? null
                      : GoalValidator.validateAmount(v, allowZero: true),
                ),
              ),
              const SizedBox(height: 20),
              const Text('Target date'),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _saving ? null : _selectDate,
                icon: const Icon(Icons.calendar_today),
                label: Text(
                  _date == null
                      ? 'Select date'
                      : DateFormat('dd MMM yyyy').format(_date!),
                ),
              ),
              const SizedBox(height: 28),
              FinancePrimaryButton(
                label: _editing ? 'Save Changes' : 'Create Goal',
                onPressed: _save,
                isLoading: _saving,
              ),
            ],
          ),
        ),
      ),
    ),
  );
  Widget _field(Widget child) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    decoration: financeFieldDecoration(),
    child: child,
  );
}
