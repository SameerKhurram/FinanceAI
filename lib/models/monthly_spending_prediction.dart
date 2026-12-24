class MonthlySpendingPrediction {
  const MonthlySpendingPrediction({
    required this.targetMonth,
    required this.predictedSpending,
    required this.historyMonths,
    required this.trainingSamples,
    required this.model,
    required this.disclaimer,
  });

  final String targetMonth;
  final double predictedSpending;
  final int historyMonths;
  final int trainingSamples;
  final String model;
  final String disclaimer;

  factory MonthlySpendingPrediction.fromJson(Map<String, dynamic> data) {
    final month = data['target_month'];
    final spending = data['predicted_spending'];
    final history = data['history_months'];
    final samples = data['training_samples'];
    final model = data['model'];
    final disclaimer = data['disclaimer'];
    if (data['status'] != 'success' || month is! String ||
        !RegExp(r'^[0-9]{4}-(0[1-9]|1[0-2])$').hasMatch(month) ||
        spending is! num || !spending.toDouble().isFinite || spending < 0 ||
        history is! int || history < 1 || samples is! int || samples < 1 ||
        model is! String || model.isEmpty ||
        disclaimer is! String || disclaimer.trim().isEmpty) {
      throw const FormatException('Malformed prediction response.');
    }
    return MonthlySpendingPrediction(
      targetMonth: month,
      predictedSpending: spending.toDouble(),
      historyMonths: history,
      trainingSamples: samples,
      model: model,
      disclaimer: disclaimer,
    );
  }
}
