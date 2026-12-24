import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';
import 'package:intl/intl.dart';

import '../models/category_budget.dart';
import '../services/budget_service.dart';
import '../utils/budget_validator.dart';
import '../utils/money_input_formatter.dart';
import '../utils/transaction_validator.dart';
import '../widgets/finance_form_controls.dart';

class AddEditBudgetScreen extends StatefulWidget {
  const AddEditBudgetScreen({
    super.key,
    required this.selectedMonth,
    this.existingBudget,
    this.existingCategories = const {},
    this.budgetService,
  });

  final DateTime selectedMonth;
  final CategoryBudget? existingBudget;
  final Set<String> existingCategories;
  final BudgetService? budgetService;

  @override
  State<AddEditBudgetScreen> createState() => _AddEditBudgetScreenState();
}

class _AddEditBudgetScreenState extends State<AddEditBudgetScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _limitController;
  String? _category;
  bool _isSaving = false;

  bool get _isEditing => widget.existingBudget != null;
  DateTime get _month => widget.existingBudget == null
      ? widget.selectedMonth
      : DateTime(widget.existingBudget!.year, widget.existingBudget!.month);

  @override
  void initState() {
    super.initState();
    _limitController = TextEditingController(
      text: widget.existingBudget?.limit.toString() ?? '',
    );
    _category = widget.existingBudget?.category;
  }

  @override
  void dispose() {
    _limitController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_isSaving || !_formKey.currentState!.validate()) return;
    final budget = CategoryBudget(
      id: widget.existingBudget?.id ?? '',
      category: _category!,
      limit: TransactionValidator.parseAmount(_limitController.text)!,
      month: _month.month,
      year: _month.year,
    );
    final error = BudgetValidator.validate(
      category: budget.category,
      limit: budget.limit,
      month: budget.month,
      year: budget.year,
      allowLegacy: _isEditing,
    );
    if (error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    setState(() => _isSaving = true);
    try {
      final service = widget.budgetService ?? BudgetService();
      if (_isEditing) {
        await service.updateBudget(budget);
      } else {
        await service.createBudget(budget);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isEditing
                ? 'Budget updated successfully.'
                : 'Budget created successfully.',
          ),
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is BudgetServiceException
                  ? error.message
                  : 'Unable to save this budget. Please try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final choices = BudgetValidator.selectableCategories
        .where(
          (category) => _isEditing
              ? category == _category
              : !widget.existingCategories.contains(category),
        )
        .toList();
    if (_isEditing && _category != null && !choices.contains(_category)) {
      choices.add(_category!);
    }
    final monthLabel = DateFormat('MMMM yyyy').format(_month);
    return PopScope(
      canPop: !_isSaving,
      child: Scaffold(
        appBar: FinanceGradientAppBar(title: Text(_isEditing ? 'Edit Budget' : 'Add Budget')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  monthLabel,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Monthly category budget. Select another month from the Budget tab.',
                ),
                const SizedBox(height: 24),
                if (choices.isEmpty)
                  Text('All categories already have budgets for $monthLabel.')
                else ...[
                  const Text('Category'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    decoration: financeFieldDecoration(),
                    child: DropdownButtonFormField<String>(
                      initialValue: _category,
                      isExpanded: true,
                      decoration: financeInputDecoration(
                        hintText: 'Select a category',
                      ),
                      items: choices
                          .map(
                            (category) => DropdownMenuItem(
                              value: category,
                              child: Text(category),
                            ),
                          )
                          .toList(),
                      onChanged: _isEditing || _isSaving
                          ? null
                          : (value) => setState(() => _category = value),
                      validator: (value) =>
                          value == null ? 'Please select a category.' : null,
                    ),
                  ),
                  const SizedBox(height: 24),
                  const Text('Budget Limit (PKR)'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    decoration: financeFieldDecoration(),
                    child: TextFormField(
                      controller: _limitController,
                      enabled: !_isSaving,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: const [MoneyInputFormatter()],
                      decoration: financeInputDecoration(
                        hintText: 'Enter a positive amount',
                      ),
                      validator: BudgetValidator.validateLimit,
                    ),
                  ),
                  const SizedBox(height: 32),
                  FinancePrimaryButton(
                    label: _isEditing ? 'Save Changes' : 'Create Budget',
                    onPressed: _save,
                    isLoading: _isSaving,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
