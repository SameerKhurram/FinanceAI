import pandas as pd
import numpy as np

from sklearn.linear_model import LinearRegression
from sklearn.metrics import mean_absolute_error, mean_squared_error, r2_score


DATASET_PATH = "datasets/Personal_Finance_Dataset.csv"


# --------------------------------------------------
# 1. Load and clean dataset
# --------------------------------------------------

df = pd.read_csv(DATASET_PATH)

df["Date"] = pd.to_datetime(df["Date"], errors="coerce")
df["Amount"] = pd.to_numeric(df["Amount"], errors="coerce")

expenses = df[
    (df["Type"] == "Expense")
    & (df["Category"] != "Salary")
    & (df["Date"].notna())
    & (df["Amount"].notna())
    & (df["Amount"] > 0)
].copy()

expenses["Month"] = expenses["Date"].dt.to_period("M")

monthly = (
    expenses.groupby("Month")["Amount"]
    .sum()
    .sort_index()
)

print("Dataset months:", len(monthly))
print("Range:", monthly.index.min(), "to", monthly.index.max())
print()


# --------------------------------------------------
# 2. Feature creation
# --------------------------------------------------

def are_consecutive(months):
    for i in range(1, len(months)):
        if months[i] != months[i - 1] + 1:
            return False
    return True


def build_training_data(history):
    months = list(history.index)
    values = history.values

    X = []
    y = []

    for i in range(3, len(history)):
        sequence = months[i - 3:i + 1]

        if not are_consecutive(sequence):
            continue

        target_month = months[i]

        X.append([
            values[i - 1],       # lag 1
            values[i - 2],       # lag 2
            values[i - 3],       # lag 3
            target_month.month,  # numeric calendar month
        ])

        y.append(values[i])

    return np.array(X, dtype=float), np.array(y, dtype=float)


# --------------------------------------------------
# 3. Raw Linear Regression prediction
# --------------------------------------------------

def predict_raw(history):
    X, y = build_training_data(history)

    if len(X) == 0:
        return None

    model = LinearRegression()
    model.fit(X, y)

    target_month = history.index[-1] + 1

    features = np.array([[
        history.iloc[-1],
        history.iloc[-2],
        history.iloc[-3],
        target_month.month,
    ]])

    prediction = float(model.predict(features)[0])

    if not np.isfinite(prediction):
        return None

    return prediction


# --------------------------------------------------
# 4. Evaluate fallback strategy
# --------------------------------------------------

def evaluate(strategy_name, fallback):
    actuals = []
    predictions = []

    negative_raw_count = 0
    fallback_count = 0
    zero_count = 0
    extreme_count = 0

    # Same evaluation targets as previous experiment.
    for target_index in range(24, len(monthly)):
        history = monthly.iloc[:target_index]

        raw_prediction = predict_raw(history)

        if raw_prediction is None:
            continue

        if raw_prediction < 0:
            negative_raw_count += 1
            prediction = fallback(history)
            fallback_count += 1
        else:
            prediction = raw_prediction

        if prediction == 0:
            zero_count += 1

        actual = float(monthly.iloc[target_index])

        actuals.append(actual)
        predictions.append(prediction)

        recent_average = float(history.iloc[-3:].mean())

        if recent_average > 0 and prediction > 3 * recent_average:
            extreme_count += 1

    mae = mean_absolute_error(actuals, predictions)
    rmse = np.sqrt(mean_squared_error(actuals, predictions))
    r2 = r2_score(actuals, predictions)

    return {
        "strategy": strategy_name,
        "count": len(predictions),
        "mae": mae,
        "rmse": rmse,
        "r2": r2,
        "negative_raw": negative_raw_count,
        "fallbacks": fallback_count,
        "zeros": zero_count,
        "extreme": extreme_count,
    }


# --------------------------------------------------
# 5. Fallback methods
# --------------------------------------------------

def zero_fallback(history):
    return 0.0


def three_month_average_fallback(history):
    return float(history.iloc[-3:].mean())


# --------------------------------------------------
# 6. Compare strategies
# --------------------------------------------------

results = [
    evaluate(
        "LR + Zero Clamp",
        zero_fallback,
    ),
    evaluate(
        "LR + 3-Month Avg",
        three_month_average_fallback,
    ),
]


# --------------------------------------------------
# 7. Print results
# --------------------------------------------------

print("PREDICTION FALLBACK COMPARISON")
print("=" * 105)

print(
    f"{'Strategy':<22}"
    f"{'Predictions':<13}"
    f"{'MAE':<12}"
    f"{'RMSE':<12}"
    f"{'R2':<12}"
    f"{'Neg Raw':<10}"
    f"{'Fallbacks':<11}"
    f"{'Zeros':<8}"
    f"{'Extreme':<10}"
)

for r in results:
    print(
        f"{r['strategy']:<22}"
        f"{r['count']:<13}"
        f"{r['mae']:<12.2f}"
        f"{r['rmse']:<12.2f}"
        f"{r['r2']:<12.4f}"
        f"{r['negative_raw']:<10}"
        f"{r['fallbacks']:<11}"
        f"{r['zeros']:<8}"
        f"{r['extreme']:<10}"
    )







    # --------------------------------------------------
# 8. Robustness / stress testing
# --------------------------------------------------

print()
print("ROBUSTNESS / STRESS TEST")
print("=" * 90)


def stress_test(name, base_history, recent_values):
    test_history = base_history.copy()

    # Replace the latest 3 months with the controlled test values.
    test_history.iloc[-3:] = recent_values

    raw_prediction = predict_raw(test_history)

    if raw_prediction is None:
        print(f"{name:<25} Could not generate prediction")
        return

    recent_average = float(test_history.iloc[-3:].mean())

    zero_clamp = max(0.0, raw_prediction)

    if raw_prediction < 0:
        average_fallback = recent_average
    else:
        average_fallback = raw_prediction

    print(f"\n{name}")
    print(f"Latest 3 months:       {recent_values}")
    print(f"Raw LR prediction:     {raw_prediction:.2f}")
    print(f"Zero-clamp result:     {zero_clamp:.2f}")
    print(f"3-month average:       {recent_average:.2f}")
    print(f"Avg-fallback result:   {average_fallback:.2f}")


base_history = monthly.copy()

stress_test(
    "Stable spending",
    base_history,
    [30000, 32000, 31000],
)

stress_test(
    "Increasing spending",
    base_history,
    [30000, 40000, 50000],
)

stress_test(
    "Decreasing spending",
    base_history,
    [60000, 45000, 35000],
)

stress_test(
    "Sudden spike",
    base_history,
    [30000, 32000, 70000],
)

stress_test(
    "Spike then decline",
    base_history,
    [67900, 46000, 35550],
)



















# --------------------------------------------------
# 9. Exact FinanceAI history test
# --------------------------------------------------

print()
print("EXACT FINANCEAI HISTORY TEST")
print("=" * 90)

financeai_values = [
    32000,
    34500,
    31000,
    36000,
    33500,
    37000,
    35000,
    38500,
    34000,
    39000,
    36500,
    40000,
    26000,
    24500,
    27000,
    29000,
    67900,
    46000,
    35550,
]

financeai_months = pd.period_range(
    start="2025-04",
    periods=len(financeai_values),
    freq="M",
)

financeai_history = pd.Series(
    financeai_values,
    index=financeai_months,
    dtype=float,
)

raw_prediction = predict_raw(financeai_history)

three_month_avg = float(financeai_history.iloc[-3:].mean())
two_month_avg = float(financeai_history.iloc[-2:].mean())
last_month = float(financeai_history.iloc[-1])

print(f"History months:          {len(financeai_history)}")
print(f"Training samples:        {len(build_training_data(financeai_history)[0])}")
print()
print(f"Raw LR prediction:       {raw_prediction:.2f}")
print(f"Zero clamp:              {max(0.0, raw_prediction):.2f}")
print()
print("Possible fallbacks:")
print(f"3-month average:         {three_month_avg:.2f}")
print(f"2-month average:         {two_month_avg:.2f}")
print(f"Last month:              {last_month:.2f}")















# --------------------------------------------------
# 10. Compare fallback accuracy
# --------------------------------------------------

print()
print("FALLBACK METHOD ACCURACY COMPARISON")
print("=" * 75)


def evaluate_simple_fallback(name, predictor):
    actuals = []
    predictions = []

    # Use the same 36 target months as our LR evaluation.
    for target_index in range(24, len(monthly)):
        history = monthly.iloc[:target_index]

        prediction = predictor(history)
        actual = float(monthly.iloc[target_index])

        predictions.append(prediction)
        actuals.append(actual)

    mae = mean_absolute_error(actuals, predictions)
    rmse = np.sqrt(mean_squared_error(actuals, predictions))
    r2 = r2_score(actuals, predictions)

    return {
        "method": name,
        "count": len(predictions),
        "mae": mae,
        "rmse": rmse,
        "r2": r2,
    }


fallback_results = [
    evaluate_simple_fallback(
        "Last Month",
        lambda history: float(history.iloc[-1]),
    ),
    evaluate_simple_fallback(
        "2-Month Average",
        lambda history: float(history.iloc[-2:].mean()),
    ),
    evaluate_simple_fallback(
        "3-Month Average",
        lambda history: float(history.iloc[-3:].mean()),
    ),
]


print(
    f"{'Method':<20}"
    f"{'Predictions':<15}"
    f"{'MAE':<12}"
    f"{'RMSE':<12}"
    f"{'R2':<12}"
)

for r in fallback_results:
    print(
        f"{r['method']:<20}"
        f"{r['count']:<15}"
        f"{r['mae']:<12.2f}"
        f"{r['rmse']:<12.2f}"
        f"{r['r2']:<12.4f}"
    )








    # --------------------------------------------------
# 11. Unrealistic prediction threshold experiment
# --------------------------------------------------

print()
print("UNREALISTIC PREDICTION THRESHOLD EXPERIMENT")
print("=" * 100)


def evaluate_threshold(lower_ratio, upper_ratio):
    actuals = []
    predictions = []

    fallback_count = 0
    low_fallback_count = 0
    high_fallback_count = 0

    for target_index in range(24, len(monthly)):
        history = monthly.iloc[:target_index]

        raw_prediction = predict_raw(history)

        if raw_prediction is None:
            continue

        recent_average = float(history.iloc[-2:].mean())

        lower_bound = recent_average * lower_ratio
        upper_bound = recent_average * upper_ratio

        prediction = raw_prediction

        if raw_prediction < lower_bound:
            prediction = recent_average
            fallback_count += 1
            low_fallback_count += 1

        elif raw_prediction > upper_bound:
            prediction = recent_average
            fallback_count += 1
            high_fallback_count += 1

        actual = float(monthly.iloc[target_index])

        actuals.append(actual)
        predictions.append(prediction)

    mae = mean_absolute_error(actuals, predictions)
    rmse = np.sqrt(mean_squared_error(actuals, predictions))
    r2 = r2_score(actuals, predictions)

    return {
        "rule": f"{lower_ratio:.2f}x - {upper_ratio:.2f}x",
        "mae": mae,
        "rmse": rmse,
        "r2": r2,
        "fallbacks": fallback_count,
        "low": low_fallback_count,
        "high": high_fallback_count,
    }


threshold_results = [
    evaluate_threshold(0.25, 3.00),
    evaluate_threshold(0.50, 2.00),
    evaluate_threshold(0.60, 1.75),
    evaluate_threshold(0.75, 1.50),
]


print(
    f"{'Allowed LR Range':<20}"
    f"{'MAE':<12}"
    f"{'RMSE':<12}"
    f"{'R2':<12}"
    f"{'Fallbacks':<12}"
    f"{'Too Low':<10}"
    f"{'Too High':<10}"
)

for r in threshold_results:
    print(
        f"{r['rule']:<20}"
        f"{r['mae']:<12.2f}"
        f"{r['rmse']:<12.2f}"
        f"{r['r2']:<12.4f}"
        f"{r['fallbacks']:<12}"
        f"{r['low']:<10}"
        f"{r['high']:<10}"
    )


# Check the exact current FinanceAI prediction against each rule.

print()
print("CURRENT FINANCEAI CASE")
print("=" * 100)

financeai_raw = predict_raw(financeai_history)
financeai_recent_average = float(financeai_history.iloc[-2:].mean())

print(f"Raw LR prediction:       {financeai_raw:.2f}")
print(f"2-month average:         {financeai_recent_average:.2f}")
print()

for lower_ratio, upper_ratio in [
    (0.25, 3.00),
    (0.50, 2.00),
    (0.60, 1.75),
    (0.75, 1.50),
]:
    lower_bound = financeai_recent_average * lower_ratio
    upper_bound = financeai_recent_average * upper_ratio

    use_fallback = (
        financeai_raw < lower_bound
        or financeai_raw > upper_bound
    )

    final_prediction = (
        financeai_recent_average
        if use_fallback
        else financeai_raw
    )

    print(
        f"{lower_ratio:.2f}x - {upper_ratio:.2f}x | "
        f"Range: {lower_bound:.2f} to {upper_bound:.2f} | "
        f"Fallback: {use_fallback} | "
        f"Final: {final_prediction:.2f}"
    )