import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../models/finance_transaction.dart';
import '../models/user_profile.dart';
import '../services/auth_service.dart';
import '../services/transaction_service.dart';
import '../services/user_profile_service.dart';
import '../utils/investment_financial_summary.dart';
import '../utils/investment_return_calculator.dart';
import '../utils/investment_suggestion_rules.dart';
import '../utils/money_format.dart';
import '../utils/money_input_formatter.dart';
import '../widgets/finance_form_controls.dart';

class InvestmentsScreen extends StatefulWidget {
  const InvestmentsScreen({
    super.key,
    this.transactionService,
    this.transactionsStream,
    this.userProfileService,
    this.userId,
    this.referenceDate,
  });

  final TransactionService? transactionService;
  final Stream<List<FinanceTransaction>>? transactionsStream;
  final UserProfileService? userProfileService;
  final String? userId;
  final DateTime? referenceDate;

  @override
  State<InvestmentsScreen> createState() => _InvestmentsScreenState();
}

class _InvestmentsScreenState extends State<InvestmentsScreen> {
  late final Stream<List<FinanceTransaction>> _transactions =
      widget.transactionsStream ??
      (widget.transactionService ?? TransactionService()).watchTransactions();
  late final String? _userId = widget.userId ?? _currentUserId();
  late final UserProfileService _profileService =
      widget.userProfileService ?? UserProfileService();
  late final Stream<UserProfile?>? _profileStream = _userId == null
      ? null
      : _profileService.profileStream(_userId);

  @override
  Widget build(BuildContext context) {
    final now = widget.referenceDate ?? DateTime.now();
    const pageBackground = Color(0xFFF6F9FB);
    return Scaffold(
      backgroundColor: pageBackground,
      appBar: FinanceGradientAppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.maybePop(context),
        ),
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              Text(
                'Investment Insights',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                'Understand your finances before investing.',
                style: TextStyle(color: Colors.white, fontSize: 11),
              ),
            ],
          )
        ),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            StreamBuilder<List<FinanceTransaction>>(
              stream: _transactions,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData) {
                  return const SizedBox(
                    height: 220,
                    child: Center(
                      child: CircularProgressIndicator(
                        color: Color(0xFF00BFA5),
                      ),
                    ),
                  );
                }
                if (snapshot.hasError) {
                  final message = snapshot.error is TransactionServiceException
                      ? (snapshot.error as TransactionServiceException).message
                      : 'Unable to load your transactions. Please try again.';
                  return _MessageCard(icon: Icons.error_outline, text: message);
                }

                final summary = InvestmentFinancialSummary.fromTransactions(
                  snapshot.data ?? const <FinanceTransaction>[],
                  referenceDate: now,
                );
                return Column(
                  children: [
                    _SurplusCard(summary: summary, month: now),
                    const SizedBox(height: 16),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final incomeCard = _MonthlyAmountCard(
                          title: 'Monthly Income',
                          amount: summary.income,
                          icon: Icons.south_west_rounded,
                          color: const Color(0xFF00897B),
                        );
                        final expenseCard = _MonthlyAmountCard(
                          title: 'Monthly Expenses',
                          amount: summary.expenses,
                          icon: Icons.north_east_rounded,
                          color: const Color(0xFFE57373),
                        );
                        if (constraints.maxWidth < 360) {
                          return Column(
                            children: [
                              incomeCard,
                              const SizedBox(height: 12),
                              expenseCard,
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: incomeCard),
                            const SizedBox(width: 12),
                            Expanded(child: expenseCard),
                          ],
                        );
                      },
                    ),
                    if (summary.isEmpty) ...[
                      const SizedBox(height: 16),
                      const _MessageCard(
                        icon: Icons.info_outline,
                        text: 'No transactions recorded this month.',
                      ),
                    ],
                    const SizedBox(height: 12),
                    const _MessageCard(
                      icon: Icons.lightbulb_outline,
                      text:
                          'Monthly surplus is a financial summary, not necessarily money available to invest.',
                    ),
                    const SizedBox(height: 24),
                    if (_profileStream == null)
                      const _MessageCard(
                        icon: Icons.person_outline,
                        text:
                            'Sign in to save a risk preference and explore options.',
                      )
                    else
                      _RiskAndSuggestionsSection(
                        profileStream: _profileStream,
                        profileService: _profileService,
                        userId: _userId!,
                        summary: summary,
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),
            const _InvestmentReturnCalculatorSection(),
          ],
        ),
      ),
    );
  }
}

String? _currentUserId() {
  try {
    return AuthService().currentUser?.uid;
  } on Object {
    return null;
  }
}

class _InvestmentReturnCalculatorSection extends StatefulWidget {
  const _InvestmentReturnCalculatorSection();

  @override
  State<_InvestmentReturnCalculatorSection> createState() =>
      _InvestmentReturnCalculatorSectionState();
}

class _InvestmentReturnCalculatorSectionState
    extends State<_InvestmentReturnCalculatorSection> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _rateController = TextEditingController();
  final _yearsController = TextEditingController();
  InvestmentReturnResult? _result;
  String? _calculationError;

  @override
  void dispose() {
    _amountController.dispose();
    _rateController.dispose();
    _yearsController.dispose();
    super.dispose();
  }

  void _calculate() {
    if (!_formKey.currentState!.validate()) {
      setState(() {
        _result = null;
        _calculationError = null;
      });
      return;
    }
    try {
      final amount = double.parse(
        _amountController.text.trim().replaceAll(',', ''),
      );
      final rate = double.parse(_rateController.text.trim());
      final years = int.parse(_yearsController.text.trim());
      setState(() {
        _result = InvestmentReturnCalculator.calculate(
          amount: amount,
          annualReturnPercent: rate,
          years: years,
        );
        _calculationError = null;
      });
    } on Object {
      setState(() {
        _result = null;
        _calculationError =
            'Unable to calculate with these values. Please review the limits.';
      });
    }
  }

  void _clearResult(String _) {
    if (_result == null && _calculationError == null) return;
    setState(() {
      _result = null;
      _calculationError = null;
    });
  }

  @override
  Widget build(BuildContext context) => Card(
    key: const ValueKey('investment-return-calculator-card'),
    color: Colors.white,
    elevation: 0,
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: Colors.grey.shade200),
    ),
    child: ExpansionTile(
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: const Color(0xFFE8F5F3),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Icon(
          Icons.calculate_outlined,
          color: Color(0xFF00897B),
          size: 20,
        ),
      ),
      title: const Text(
        'Investment Return Calculator',
        style: TextStyle(
          color: Color(0xFF202B36),
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: const Text(
        'Explore a hypothetical result using your assumptions.',
        style: TextStyle(color: Color(0xFF667085), fontSize: 12),
      ),
      tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        const Divider(height: 1),
        const SizedBox(height: 14),
        Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _calculatorInput(
                label: 'Investment Amount (PKR)',
                controller: _amountController,
                hint: 'Enter an amount from PKR 1 to 100,000,000',
                suffix: 'PKR',
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: const [MoneyInputFormatter()],
                validator: InvestmentReturnCalculator.validateAmount,
              ),
              const SizedBox(height: 14),
              _calculatorInput(
                label: 'Assumed Annual Growth / Loss (%)',
                controller: _rateController,
                hint: 'Enter a rate from -100 to 100',
                suffix: '%',
                helperText:
                    'Enter a positive percentage for growth or a negative '
                    'percentage to simulate a loss.',
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                validator: InvestmentReturnCalculator.validateAnnualReturn,
              ),
              const SizedBox(height: 14),
              _calculatorInput(
                label: 'Investment Duration (Years)',
                controller: _yearsController,
                hint: 'Enter 1 to 50 whole years',
                suffix: 'Years',
                keyboardType: TextInputType.number,
                validator: InvestmentReturnCalculator.validateDuration,
              ),
              const SizedBox(height: 18),
              FinancePrimaryButton(label: 'Calculate', onPressed: _calculate),
            ],
          ),
        ),
        if (_calculationError != null) ...[
          const SizedBox(height: 12),
          Text(
            _calculationError!,
            style: const TextStyle(color: Color(0xFFC45B45), fontSize: 12),
          ),
        ],
        if (_result case final result?) ...[
          const SizedBox(height: 14),
          _CalculatorResultCard(result: result),
        ],
        const SizedBox(height: 12),
        const Text(
          'This calculator shows hypothetical results based on your assumptions. '
          'Actual investments may gain or lose value. Returns are not guaranteed. '
          'Fees, taxes, and inflation are not included.',
          style: TextStyle(color: Color(0xFF667085), fontSize: 11, height: 1.4),
        ),
      ],
    ),
  );

  Widget _calculatorInput({
    required String label,
    required TextEditingController controller,
    required String hint,
    required String suffix,
    required TextInputType keyboardType,
    required String? Function(String?) validator,
    String? helperText,
    List<TextInputFormatter> inputFormatters = const [],
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: const TextStyle(
          color: Color(0xFF344054),
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 6),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        decoration: financeFieldDecoration(),
        child: TextFormField(
          controller: controller,
          keyboardType: keyboardType,
          inputFormatters: inputFormatters,
          onChanged: _clearResult,
          validator: validator,
          decoration: financeInputDecoration(
            hintText: hint,
          ).copyWith(suffixText: suffix),
        ),
      ),
      if (helperText != null) ...[
        const SizedBox(height: 5),
        Text(
          helperText,
          style: const TextStyle(
            color: Color(0xFF667085),
            fontSize: 11,
            height: 1.35,
          ),
        ),
      ],
    ],
  );
}

class _CalculatorResultCard extends StatelessWidget {
  const _CalculatorResultCard({required this.result});

  final InvestmentReturnResult result;

  @override
  Widget build(BuildContext context) {
    final profitOrLoss = result.profitOrLoss;
    final tone = profitOrLoss > 0
        ? const Color(0xFF00897B)
        : profitOrLoss < 0
        ? const Color(0xFFC45B45)
        : const Color(0xFF667085);
    return Container(
      key: const ValueKey('investment-calculator-result-card'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF6F9FB),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Hypothetical Future Value',
            style: TextStyle(fontSize: 12, color: Color(0xFF667085)),
          ),
          const SizedBox(height: 3),
          Text(
            formatPkr(result.futureValue),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          const Text(
            'Hypothetical Profit / Loss',
            style: TextStyle(fontSize: 12, color: Color(0xFF667085)),
          ),
          const SizedBox(height: 3),
          Text(
            formatPkr(profitOrLoss),
            style: TextStyle(
              color: tone,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _RiskAndSuggestionsSection extends StatefulWidget {
  const _RiskAndSuggestionsSection({
    required this.profileStream,
    required this.profileService,
    required this.userId,
    required this.summary,
  });

  final Stream<UserProfile?> profileStream;
  final UserProfileService profileService;
  final String userId;
  final InvestmentFinancialSummary summary;

  @override
  State<_RiskAndSuggestionsSection> createState() =>
      _RiskAndSuggestionsSectionState();
}

class _RiskAndSuggestionsSectionState
    extends State<_RiskAndSuggestionsSection> {
  String? _savedPreference;
  String? _pendingPreference;
  bool _hasPendingPreference = false;
  bool _profileLoaded = false;
  bool _saving = false;
  int _revision = 0;
  Future<void> _writeQueue = Future<void>.value();

  Future<void> _selectPreference(String? preference) async {
    final revision = ++_revision;
    setState(() {
      _pendingPreference = preference;
      _hasPendingPreference = true;
      _saving = true;
    });
    _writeQueue = _writeQueue.then((_) async {
      try {
        await widget.profileService.updateInvestmentRiskPreference(
          userId: widget.userId,
          preference: preference,
        );
        if (!mounted) return;
        setState(() {
          _savedPreference = preference;
          _profileLoaded = true;
          if (revision == _revision) {
            _pendingPreference = null;
            _hasPendingPreference = false;
            _saving = false;
          }
        });
      } on Object {
        if (!mounted || revision != _revision) return;
        setState(() {
          _pendingPreference = null;
          _hasPendingPreference = false;
          _saving = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not save your risk preference. Your last saved choice is unchanged.',
            ),
          ),
        );
      }
    });
    await _writeQueue;
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<UserProfile?>(
    stream: widget.profileStream,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const _MessageCard(
          icon: Icons.error_outline,
          text: 'Could not load your saved risk preference. Please try again.',
        );
      }
      if (snapshot.connectionState == ConnectionState.waiting &&
          !snapshot.hasData &&
          !_profileLoaded) {
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(20),
            child: CircularProgressIndicator(color: Color(0xFF00BFA5)),
          ),
        );
      }

      if (!_hasPendingPreference && snapshot.hasData) {
        _savedPreference = snapshot.data?.investmentRiskPreference;
        _profileLoaded = true;
      } else if (!_hasPendingPreference &&
          snapshot.connectionState != ConnectionState.waiting) {
        _profileLoaded = true;
      }

      final preference = _hasPendingPreference
          ? _pendingPreference
          : _savedPreference;
      final result = InvestmentSuggestionRules.evaluate(
        riskPreference: preference,
        summary: widget.summary,
      );
      final tone = widget.summary.isEmpty
          ? _GuidanceTone.information
          : widget.summary.surplus < 0
          ? _GuidanceTone.caution
          : widget.summary.surplus == 0
          ? _GuidanceTone.neutral
          : preference == null
          ? _GuidanceTone.prompt
          : _GuidanceTone.positive;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionHeading(
            icon: Icons.tune_rounded,
            title: 'Your Risk Preference',
            subtitle: 'How much risk are you comfortable taking?',
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: _RiskChoiceCard(
                  value: 'low',
                  label: 'Low',
                  icon: Icons.shield_outlined,
                  accent: const Color(0xFF00897B),
                  selected: preference == 'low',
                  onTap: preference == 'low'
                      ? null
                      : () => _selectPreference('low'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _RiskChoiceCard(
                  value: 'medium',
                  label: 'Medium',
                  icon: Icons.balance_rounded,
                  accent: const Color(0xFFB7791F),
                  selected: preference == 'medium',
                  onTap: preference == 'medium'
                      ? null
                      : () => _selectPreference('medium'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _RiskChoiceCard(
                  value: 'high',
                  label: 'High',
                  icon: Icons.trending_up_rounded,
                  accent: const Color(0xFFC45B45),
                  selected: preference == 'high',
                  onTap: preference == 'high'
                      ? null
                      : () => _selectPreference('high'),
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: preference == null
                  ? null
                  : () => _selectPreference(null),
              icon: const Icon(Icons.restart_alt_rounded, size: 18),
              label: const Text('Not Selected'),
            ),
          ),
          if (_saving) ...[
            const SizedBox(height: 2),
            const LinearProgressIndicator(
              minHeight: 2,
              color: Color(0xFF00A891),
              backgroundColor: Color(0xFFE5F2F0),
            ),
            const SizedBox(height: 5),
            const Text(
              'Saving your preference…',
              style: TextStyle(color: Colors.black54, fontSize: 12),
            ),
          ],
          const SizedBox(height: 22),
          const _SectionHeading(
            icon: Icons.lightbulb_outline_rounded,
            title: 'Investment Options to Explore',
          ),
          const SizedBox(height: 10),
          _GuidancePanel(text: result.guidance, tone: tone),
          if (result.suggestions.length == 2) ...[
            const SizedBox(height: 10),
            _InvestmentComparison(
              suggestions: result.suggestions,
              riskPreference: preference,
            ),
          ],
          const SizedBox(height: 12),
          const _DisclaimerPanel(),
        ],
      );
    },
  );
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: const Color(0xFFE8F5F3),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: const Color(0xFF00897B), size: 19),
      ),
      const SizedBox(width: 11),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 3),
              Text(
                subtitle!,
                style: const TextStyle(color: Colors.black54, fontSize: 13),
              ),
            ],
          ],
        ),
      ),
    ],
  );
}

class _RiskChoiceCard extends StatelessWidget {
  const _RiskChoiceCard({
    required this.value,
    required this.label,
    required this.icon,
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  final String value;
  final String label;
  final IconData icon;
  final Color accent;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: '$label risk preference',
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(15),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          constraints: const BoxConstraints(minHeight: 78),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? accent.withValues(alpha: 0.08) : Colors.white,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: selected ? accent : const Color(0xFFE3E9ED),
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: accent, size: 20),
                  if (selected) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.check_circle, color: accent, size: 15),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    color: selected ? accent : const Color(0xFF344054),
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

enum _GuidanceTone { information, caution, neutral, prompt, positive }

class _GuidancePanel extends StatelessWidget {
  const _GuidancePanel({required this.text, required this.tone});

  final String text;
  final _GuidanceTone tone;

  @override
  Widget build(BuildContext context) {
    final (color, background, icon) = switch (tone) {
      _GuidanceTone.information => (
        const Color(0xFF287A83),
        const Color(0xFFEEF7F8),
        Icons.receipt_long_outlined,
      ),
      _GuidanceTone.caution => (
        const Color(0xFF9A6A16),
        const Color(0xFFFFF7E8),
        Icons.warning_amber_rounded,
      ),
      _GuidanceTone.neutral => (
        const Color(0xFF5F6B76),
        const Color(0xFFF1F4F6),
        Icons.balance_outlined,
      ),
      _GuidanceTone.prompt => (
        const Color(0xFF287A83),
        const Color(0xFFEEF7F8),
        Icons.touch_app_outlined,
      ),
      _GuidanceTone.positive => (
        const Color(0xFF177C6D),
        const Color(0xFFEDF7F4),
        Icons.info_outline_rounded,
      ),
    };
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: color.withValues(alpha: 0.12)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 21),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: color, fontSize: 13, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

class _DisclaimerPanel extends StatelessWidget {
  const _DisclaimerPanel();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xFFF7F9FA),
      borderRadius: BorderRadius.circular(15),
      border: Border.all(color: const Color(0xFFE6EBEF)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.shield_outlined, color: Color(0xFF667085), size: 19),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                InvestmentSuggestionRules.disclaimer,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: Color(0xFF475467),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                InvestmentSuggestionRules.planningReminder,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: Colors.grey.shade700,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _InvestmentComparison extends StatelessWidget {
  const _InvestmentComparison({
    required this.suggestions,
    required this.riskPreference,
  });

  final List<InvestmentSuggestion> suggestions;
  final String? riskPreference;

  @override
  Widget build(BuildContext context) {
    final riskLabel = switch (riskPreference) {
      'low' => 'LOW RISK',
      'medium' => 'MEDIUM RISK',
      'high' => 'HIGH RISK',
      _ => 'RISK NOT SELECTED',
    };
    final riskColor = switch (riskPreference) {
      'low' => const Color(0xFF00897B),
      'medium' => const Color(0xFFB7791F),
      'high' => const Color(0xFFC45B45),
      _ => const Color(0xFF667085),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Compare Investment Options',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                color: riskColor.withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                riskLabel,
                style: TextStyle(
                  color: riskColor,
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (final suggestion in suggestions) ...[
          _InvestmentOptionCard(suggestion: suggestion),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _InvestmentOptionCard extends StatelessWidget {
  const _InvestmentOptionCard({required this.suggestion});

  final InvestmentSuggestion suggestion;

  IconData get _icon => switch (suggestion.name) {
    'Savings Accounts' => Icons.savings_outlined,
    'Money Market Mutual Funds' => Icons.account_balance_wallet_outlined,
    'Diversified Mutual Funds' => Icons.pie_chart_outline_rounded,
    'Government Securities' => Icons.account_balance_outlined,
    'Equity Mutual Funds' => Icons.pie_chart_outline_rounded,
    'Individual Stocks' => Icons.show_chart_rounded,
    _ => Icons.account_balance_outlined,
  };

  String get _summary {
    const maxCharacters = 48;
    final about = suggestion.about;
    if (about.length <= maxCharacters) return about;
    final preview = about.substring(0, maxCharacters);
    return '${preview.substring(0, preview.lastIndexOf(' '))}…';
  }

  @override
  Widget build(BuildContext context) => Card(
    key: ValueKey('investment-option-card-${suggestion.name}'),
    color: Colors.white,
    elevation: 0,
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: Colors.grey.shade200),
    ),
    child: ExpansionTile(
      key: PageStorageKey('investment-option-${suggestion.name}'),
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: const Color(0xFFE8F5F3),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(_icon, color: Color(0xFF00897B), size: 20),
      ),
      title: Text(
        suggestion.name,
        style: const TextStyle(
          color: Color(0xFF202B36),
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Text(
          _summary,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xFF667085),
            fontSize: 12,
            height: 1.35,
          ),
        ),
      ),
      tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 1),
        const SizedBox(height: 12),
        _InvestmentDetail(label: 'About', value: suggestion.about),
        _InvestmentDetail(
          label: 'Potential Benefit',
          value: suggestion.potentialBenefit,
          valueColor: const Color(0xFF20836F),
        ),
        _InvestmentDetail(
          label: 'Main Risk',
          value: suggestion.mainRisk,
          valueColor: const Color(0xFFB7791F),
        ),
        _InvestmentDetail(
          label: 'Liquidity / Time Horizon',
          value: suggestion.liquidity,
        ),
      ],
    ),
  );
}

class _InvestmentDetail extends StatelessWidget {
  const _InvestmentDetail({
    required this.label,
    required this.value,
    this.valueColor = const Color(0xFF475467),
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Color(0xFF344054),
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: TextStyle(color: valueColor, fontSize: 12, height: 1.4),
        ),
      ],
    ),
  );
}

class _SurplusCard extends StatelessWidget {
  const _SurplusCard({required this.summary, required this.month});

  final InvestmentFinancialSummary summary;
  final DateTime month;

  @override
  Widget build(BuildContext context) {
    final deficit = summary.surplus < 0;
    final zero = summary.surplus == 0;
    final title = deficit
        ? 'Estimated Monthly Deficit'
        : zero
        ? 'Monthly Income and Expenses Balance'
        : 'Estimated Monthly Surplus';
    final amount = formatPkr(summary.surplus.abs());
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(23),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF00BFA5), Color(0xFF2196F3)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF168F9C).withValues(alpha: 0.16),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  deficit
                      ? Icons.trending_down_rounded
                      : zero
                      ? Icons.horizontal_rule_rounded
                      : Icons.trending_up_rounded,
                  color: deficit ? const Color(0xFFFFD28A) : Colors.white,
                  size: 23,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'FINANCIAL OVERVIEW',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 10,
                        letterSpacing: 1.1,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              amount,
              maxLines: 1,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 36,
                fontWeight: FontWeight.bold,
                letterSpacing: -0.6,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            spacing: 10,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.calendar_month_outlined,
                    color: Colors.white70,
                    size: 16,
                  ),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(
                      DateFormat('MMMM yyyy').format(month),
                      maxLines: 2,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                  ),
                ],
              ),
              if (!zero)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: Text(
                    deficit ? 'DEFICIT' : 'POSITIVE',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      letterSpacing: 0.8,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          if (deficit) ...[
            const SizedBox(height: 15),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'Your recorded expenses exceed your income this month.',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  height: 1.3,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MonthlyAmountCard extends StatelessWidget {
  const _MonthlyAmountCard({
    required this.title,
    required this.amount,
    required this.icon,
    required this.color,
  });

  final String title;
  final double amount;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Card(
    color: Colors.white,
    elevation: 0,
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(17),
      side: BorderSide(color: Colors.grey.shade200),
    ),
    child: Padding(
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, color: color, size: 18),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF667085),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              formatPkr(amount),
              maxLines: 1,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            width: 30,
            height: 3,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ],
      ),
    ),
  );
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(15),
      border: Border.all(color: const Color(0xFFE5ECEF)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: const Color(0xFFEAF5F3),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: const Color(0xFF00897B), size: 18),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 13,
                height: 1.4,
                color: Color(0xFF475467),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
