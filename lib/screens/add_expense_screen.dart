import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';
import 'package:intl/intl.dart';

import '../models/expense_category.dart';
import '../models/finance_transaction.dart';
import '../models/income_category.dart';
import '../services/categorization_service.dart';
import '../services/income_categorization_service.dart';
import '../services/transaction_service.dart';
import '../utils/transaction_validator.dart';
import '../utils/money_input_formatter.dart';
import '../widgets/finance_form_controls.dart';
import 'csv_import_screen.dart';
import 'sms_import_screen.dart';

class AddExpenseScreen extends StatefulWidget {
  const AddExpenseScreen({
    super.key,
    this.existingTransaction,
    this.transactionService,
    this.categorizationService,
    this.incomeCategorizationService,
  });

  final FinanceTransaction? existingTransaction;
  final TransactionService? transactionService;
  final CategorizationService? categorizationService;
  final IncomeCategorizationService? incomeCategorizationService;

  @override
  State<AddExpenseScreen> createState() => _AddExpenseScreenState();
}

class _AddExpenseScreenState extends State<AddExpenseScreen> {
  final _amountController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _descriptionFocusNode = FocusNode();
  late final TransactionService _transactionService =
      widget.transactionService ?? TransactionService();
  late final CategorizationService _categorizationService =
      widget.categorizationService ?? CategorizationService();
  late final IncomeCategorizationService _incomeCategorizationService =
      widget.incomeCategorizationService ?? IncomeCategorizationService();

  String _type = TransactionType.expense;
  String? _category;
  DateTime _date = DateTime.now();
  bool _isSaving = false;
  bool _isCategorizing = false;
  bool _backendAvailable = false;
  String _newCategorySource = CategorySource.user;
  bool _userSelectedCategory = false;
  bool _categoryWasAutomaticallySet = false;
  String? _lastRequestedDescription;
  int _categorizationGeneration = 0;

  String? _amountError;
  String? _descriptionError;
  String? _categoryError;
  String? _dateError;

  bool get _isEditing => widget.existingTransaction != null;

  String? get _legacyExpenseCategory {
    final existing = widget.existingTransaction;
    if (existing == null ||
        existing.type != TransactionType.expense ||
        _type != TransactionType.expense ||
        _category != null ||
        ExpenseCategories.selectableNames.contains(existing.category)) {
      return null;
    }
    return existing.category;
  }

  String? get _legacyIncomeCategory {
    final existing = widget.existingTransaction;
    if (existing == null ||
        existing.type != TransactionType.income ||
        _type != TransactionType.income ||
        _category != null ||
        !IncomeCategories.isLegacy(existing.category)) {
      return null;
    }
    return existing.category;
  }

  @override
  void initState() {
    super.initState();
    _descriptionFocusNode.addListener(_onDescriptionFocusChanged);
    final existing = widget.existingTransaction;
    if (existing != null) {
      _type = TransactionType.isValid(existing.type)
          ? existing.type
          : TransactionType.expense;
      _amountController.text = existing.amount.toString();
      _descriptionController.text = existing.description;
      _category = _categoryIsValid(existing.category)
          ? existing.category
          : null;
      _date = existing.date;
    }
  }

  bool _categoryIsValid(String? category) => _type == TransactionType.income
      ? IncomeCategories.contains(category)
      : ExpenseCategories.selectableNames.contains(category);

  void _onDescriptionFocusChanged() {
    if (!_descriptionFocusNode.hasFocus) _requestSuggestion();
  }

  void _selectType(String type) {
    if (!TransactionType.isValid(type) || type == _type) return;
    final categoryIsValidForType = type == TransactionType.income
        ? IncomeCategories.contains(_category)
        : ExpenseCategories.selectableNames.contains(_category);
    final keepExplicitChoice =
        _userSelectedCategory && (_category == null || categoryIsValidForType);
    setState(() {
      _type = type;
      if (!categoryIsValidForType) _category = null;
      _categoryError = null;
      _newCategorySource = CategorySource.user;
      _userSelectedCategory = keepExplicitChoice;
      _categoryWasAutomaticallySet = false;
      _isCategorizing = false;
      _lastRequestedDescription = null;
      _categorizationGeneration++;
    });
  }

  Future<void> _checkBackend() async {
    var available = false;
    try {
      available = await _categorizationService.isBackendAvailable();
    } on Object {
      available = false;
    }
    if (mounted) {
      setState(() {
        _backendAvailable = available;
      });
    }
  }

  Future<void> _requestSuggestion() async {
    final description = _descriptionController.text.trim();
    if (_isEditing ||
        _userSelectedCategory ||
        description.isEmpty ||
        description == _lastRequestedDescription) {
      return;
    }
    _lastRequestedDescription = description;
    final generation = _categorizationGeneration;
    if (_type == TransactionType.income) {
      _applyAutomaticCategory(
        category: _incomeCategorizationService.categorize(description),
        source: CategorySource.user,
        type: TransactionType.income,
        description: description,
        generation: generation,
      );
      return;
    }
    if (_type != TransactionType.expense) return;
    setState(() => _isCategorizing = true);
    try {
      if (!_backendAvailable) {
        await _checkBackend();
        if (!mounted ||
            _type != TransactionType.expense ||
            generation != _categorizationGeneration ||
            description != _descriptionController.text.trim() ||
            _userSelectedCategory) {
          return;
        }
        if (!_backendAvailable) {
          _applyAutomaticCategory(
            category: 'Other',
            source: CategorySource.pending,
            type: TransactionType.expense,
            description: description,
            generation: generation,
          );
          return;
        }
      }
      CategorySuggestion? suggestion;
      try {
        suggestion = await _categorizationService.suggestCategory(
          description: description,
          amount: TransactionValidator.parseAmount(_amountController.text),
        );
      } on Object {
        suggestion = null;
      }
      final isConfident =
          suggestion != null &&
          suggestion.confidence != null &&
          suggestion.confidence! >= 0.40 &&
          ExpenseCategories.selectableNames.contains(suggestion.category);
      _applyAutomaticCategory(
        category: isConfident ? suggestion.category : 'Other',
        source: isConfident ? CategorySource.ai : CategorySource.pending,
        type: TransactionType.expense,
        description: description,
        generation: generation,
      );
    } finally {
      if (mounted && generation == _categorizationGeneration) {
        setState(() => _isCategorizing = false);
      }
    }
  }

  void _applyAutomaticCategory({
    required String category,
    required String source,
    required String type,
    required String description,
    required int generation,
  }) {
    if (!mounted ||
        _isEditing ||
        _userSelectedCategory ||
        _type != type ||
        generation != _categorizationGeneration ||
        description != _descriptionController.text.trim()) {
      return;
    }
    setState(() {
      _category = category;
      _newCategorySource = source;
      _categoryWasAutomaticallySet = true;
    });
  }

  void _onCategoryChanged(String? value) {
    setState(() {
      _category = value == '__category_not_selected__' ? null : value;
      _categoryError = null;
      _newCategorySource = CategorySource.user;
      _userSelectedCategory = true;
      _categoryWasAutomaticallySet = false;
      _isCategorizing = false;
      _categorizationGeneration++;
    });
  }

  Future<void> _showCategorySelector() async {
    final categories = _type == TransactionType.income
        ? IncomeCategories.selectableNames
        : ExpenseCategories.selectableNames;
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Text(
                  'Choose category',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ),
              ...categories.map(
                (category) => ListTile(
                  leading: _type == TransactionType.expense
                      ? Icon(
                          ExpenseCategories.byName(category).icon,
                          color: ExpenseCategories.byName(category).color,
                        )
                      : const Icon(Icons.account_balance_wallet_outlined),
                  title: Text(category),
                  trailing: _category == category
                      ? const Icon(Icons.check, color: Color(0xFF2E7D32))
                      : null,
                  onTap: () => Navigator.pop(context, category),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.clear),
                title: const Text('Not selected'),
                onTap: () =>
                    Navigator.pop(context, '__category_not_selected__'),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected != null && mounted) _onCategoryChanged(selected);
  }

  Widget _buildCategoryCard() {
    final isIncome = _type == TransactionType.income;
    final isReviewFallback =
        !isIncome &&
        _category == 'Other' &&
        (_newCategorySource == CategorySource.pending ||
            widget.existingTransaction?.categorySource ==
                CategorySource.pending);
    final heading = _isCategorizing
        ? 'Categorizing...'
        : isReviewFallback
        ? 'Review category'
        : _category == null
        ? 'Choose category'
        : !_isEditing && _categoryWasAutomaticallySet
        ? isIncome
              ? 'Automatically categorized'
              : 'AI suggestion'
        : 'Category';
    final hasAiDetection =
        !isIncome &&
        !_isEditing &&
        _categoryWasAutomaticallySet &&
        _newCategorySource == CategorySource.ai;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFFAFCFB),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE8EFEB)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (hasAiDetection) ...[
                const Icon(
                  Icons.auto_awesome,
                  size: 18,
                  color: Color(0xFF168A70),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      heading,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF59665E),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      key: const ValueKey('category-value-badge'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEAF5F0),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        _category ?? 'Not selected',
                        key: const ValueKey('category-value'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF176B58),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_isCategorizing) ...[
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
              ],
              TextButton(
                onPressed: _showCategorySelector,
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF168A70),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  visualDensity: VisualDensity.compact,
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.edit_outlined, size: 16),
                    SizedBox(width: 4),
                    Text('Change'),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_categoryError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _categoryError!,
              style: const TextStyle(color: Colors.red, fontSize: 12),
            ),
          ),
        if (_legacyExpenseCategory != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Previously: $_legacyExpenseCategory. Choose one of the current expense categories before saving.',
              style: const TextStyle(color: Colors.orange, fontSize: 12),
            ),
          ),
        if (_legacyIncomeCategory != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Previously: $_legacyIncomeCategory. Choose a current income category before saving.',
              style: const TextStyle(color: Colors.orange, fontSize: 12),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _descriptionFocusNode.removeListener(_onDescriptionFocusChanged);
    _descriptionFocusNode.dispose();
    _amountController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (selected != null) {
      setState(() {
        _date = selected;
        _dateError = null;
      });
    }
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    if (!TransactionType.isValid(_type)) return;
    final validation = TransactionValidator.validate(
      amountText: _amountController.text,
      description: _descriptionController.text,
      category: _categoryIsValid(_category) ? _category : null,
      date: _date,
    );

    setState(() {
      _amountError = validation.amountError;
      _descriptionError = validation.descriptionError;
      _categoryError = validation.categoryError;
      _dateError = validation.dateError;
    });

    if (!validation.isValid) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(validation.firstError ?? 'Please fix the form.'),
        ),
      );
      return;
    }

    final amount = TransactionValidator.parseAmount(_amountController.text)!;
    setState(() {
      _isSaving = true;
    });

    try {
      final existing = widget.existingTransaction;
      var categorySource = existing?.categorySource ?? _newCategorySource;
      if (existing != null && existing.category != _category) {
        categorySource = CategorySource.user;
      }
      if (_isEditing &&
          existing != null &&
          existing.category != _category &&
          (existing.categorySource == CategorySource.ai ||
              existing.categorySource == CategorySource.pending)) {
        categorySource = CategorySource.userCorrected;
      }

      final transaction = FinanceTransaction(
        id: existing?.id ?? '',
        amount: amount,
        description: _descriptionController.text.trim(),
        category: _category!,
        date: _date,
        type: _type,
        source: existing?.source ?? TransactionSource.manual,
        categorySource: categorySource,
        merchant: existing?.merchant,
        rawText: existing?.rawText,
        importFingerprint: existing?.importFingerprint,
        createdAt: existing?.createdAt,
        updatedAt: existing?.updatedAt,
      );

      if (_isEditing) {
        await _transactionService.updateTransaction(transaction);
      } else {
        await _transactionService.addTransaction(transaction);
      }

      if (!mounted) {
        return;
      }

      // Clear loading before navigation; an edit route is disposed by pop.
      setState(() => _isSaving = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isEditing
                ? 'Transaction updated successfully.'
                : 'Transaction saved successfully.',
          ),
        ),
      );

      if (_isEditing) {
        Navigator.pop(context, true);
      } else {
        _amountController.clear();
        _descriptionController.clear();
        setState(() {
          _category = null;
          _date = DateTime.now();
          _newCategorySource = CategorySource.user;
          _userSelectedCategory = false;
          _categoryWasAutomaticallySet = false;
          _lastRequestedDescription = null;
          _categorizationGeneration++;
        });
      }
    } on TransactionServiceException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  Widget _buildSaveButton() {
    return SizedBox(
      width: double.infinity,
      height: 54,
      child: ElevatedButton.icon(
        onPressed: _isSaving ? null : _submit,
        icon: _isSaving
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : const Icon(Icons.check_rounded, size: 19),
        label: Text(_isEditing ? 'Save Changes' : 'Save Transaction'),
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF00A985),
          foregroundColor: Colors.white,
          disabledBackgroundColor: const Color(0xFF00A985),
          disabledForegroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: FinanceGradientAppBar(
        automaticallyImplyLeading: canPop,
        leading: canPop
            ? IconButton(
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: () => Navigator.pop(context),
              )
            : null,
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _isEditing ? 'Edit Transaction' : 'Add Transaction',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Text(
                'Track your income and expenses.',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontFamily: 'Jameel Noori Nastaleeq',
                ),
              ),
            ],
          )
        ),
        actions: [
          if (!_isEditing)
            IconButton(
              tooltip: 'Import CSV',
              icon: const Icon(Icons.upload_file, color: Colors.white),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const CsvImportScreen(),
                  ),
                );
              },
            ),
          if (!_isEditing)
            IconButton(
              tooltip: 'Import SMS',
              icon: const Icon(Icons.sms_outlined, color: Colors.white),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const SmsImportScreen(),
                  ),
                );
              },
            ),
        ],
      ),
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                expandedInsets: EdgeInsets.zero,
                style: SegmentedButton.styleFrom(
                  backgroundColor: const Color(0xFFF8FAFC),
                  foregroundColor: const Color(0xFF68736B),
                  selectedBackgroundColor: const Color(0xFFE5F4EE),
                  selectedForegroundColor: const Color(0xFF087B63),
                  side: const BorderSide(color: Color(0xFFE4EAE7)),
                  textStyle: const TextStyle(fontWeight: FontWeight.w600),
                ),
                segments: const [
                  ButtonSegment(
                    value: TransactionType.expense,
                    label: Center(child: Text('Expense')),
                  ),
                  ButtonSegment(
                    value: TransactionType.income,
                    label: Center(child: Text('Income')),
                  ),
                ],
                selected: {_type},
                onSelectionChanged:
                    widget.existingTransaction != null &&
                        widget.existingTransaction!.source !=
                            TransactionSource.manual
                    ? null
                    : (selection) => _selectType(selection.first),
              ),
            ),
            const SizedBox(height: 28),
            const Center(
              child: Text(
                'Enter amount',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFF68736B),
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text(
                    'PKR',
                    style: TextStyle(
                      color: Color(0xFF168A70),
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    fit: FlexFit.loose,
                    child: TextField(
                      controller: _amountController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: const [MoneyInputFormatter()],
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFF17221A),
                        fontSize: 36,
                        fontWeight: FontWeight.w700,
                      ),
                      decoration: financeInputDecoration(
                        hintText: '0',
                        errorText: _amountError,
                      ),
                      onChanged: (_) {
                        if (_amountError != null) {
                          setState(() => _amountError = null);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
            if (_amountError != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _amountError!,
                  style: const TextStyle(color: Colors.red, fontSize: 12),
                ),
              ),
            const SizedBox(height: 22),
            const Text(
              'Description',
              style: TextStyle(
                color: Color(0xFF26332B),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              decoration: financeFieldDecoration(),
              child: TextField(
                controller: _descriptionController,
                focusNode: _descriptionFocusNode,
                decoration: financeInputDecoration(
                  hintText: _type == TransactionType.income
                      ? 'Enter description (e.g., Salary, Bonus, Gift)'
                      : 'Enter description (e.g., Grocery, Fuel, Rent)',
                ),
                onChanged: (_) {
                  setState(() {
                    _descriptionError = null;
                    _lastRequestedDescription = null;
                    _categorizationGeneration++;
                    _isCategorizing = false;
                    if (_categoryWasAutomaticallySet) {
                      _category = null;
                      _newCategorySource = CategorySource.user;
                      _categoryWasAutomaticallySet = false;
                    }
                  });
                },
              ),
            ),
            if (_descriptionError != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _descriptionError!,
                  style: const TextStyle(color: Colors.red, fontSize: 12),
                ),
              ),
            const SizedBox(height: 10),
            _buildCategoryCard(),
            const SizedBox(height: 18),
            const Text(
              'Date',
              style: TextStyle(
                color: Color(0xFF26332B),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            InkWell(
              key: const ValueKey('transaction-date-row'),
              onTap: _pickDate,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    const Icon(
                      Icons.calendar_month_outlined,
                      color: Color(0xFF168A70),
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      DateFormat('dd MMM yyyy').format(_date),
                      style: const TextStyle(
                        color: Color(0xFF26332B),
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const Spacer(),
                    const Icon(
                      Icons.chevron_right,
                      color: Color(0xFF7C8880),
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),
            if (_dateError != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _dateError!,
                  style: const TextStyle(color: Colors.red, fontSize: 12),
                ),
              ),
            const SizedBox(height: 18),
            _buildSaveButton(),
          ],
        ),
      ),
    );
  }
}
