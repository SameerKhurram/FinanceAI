import pandas as pd
import numpy as np

from sklearn.linear_model import LinearRegression
from sklearn.metrics import mean_absolute_error, mean_squared_error, r2_score


DATASET_PATH = "datasets/Personal_Finance_Dataset.csv"

# Different minimum-history rules we want to compare.
MIN_HISTORY_OPTIONS = [6, 9, 12, 18, 24]


# --------------------------------------------------
# 1. Load and clean the selected ML dataset
# --------------------------------------------------

df = pd.read_csv(DATASET_PATH)

df["Date"] = pd.to_datetime(df["Date"], errors="coerce")
df["Amount"] = pd.to_numeric(df["Amount"], errors="coerce")

# Same cleaning rule used in our previous experiments:
# Expense only, but exclude Salary incorrectly marked as Expense.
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
# 2. Helper functions
# --------------------------------------------------

def are_consecutive(months):
    """Return True when all supplied monthly periods are consecutive."""
    for i in range(1, len(months)):
        if months[i] != months[i - 1] + 1:
            return False
    return True


def build_training_data(history):
    """
    Features:
      lag1 = previous month
      lag2 = two months back
      lag3 = three months back
      target_calendar_month = month number of target

    Target:
      actual spending in target month
    """

    months = list(history.index)
    values = history.values

    X = []
    y = []

    for i in range(3, len(history)):
        predecessor_months = months[i - 3:i]
        target_month = months[i]

        # Same important production idea:
        # do not pretend missing months are zero.
        if not are_consecutive(predecessor_months + [target_month]):
            continue

        X.append([
            values[i - 1],       # lag1
            values[i - 2],       # lag2
            values[i - 3],       # lag3
            target_month.month,  # numeric calendar feature
        ])

        y.append(values[i])

    return np.array(X, dtype=float), np.array(y, dtype=float)


def predict_next_month(history):
    """Fit LR on supplied history and predict immediately following month."""

    X, y = build_training_data(history)

    if len(X) == 0:
        return None

    model = LinearRegression()
    model.fit(X, y)

    latest_month = history.index[-1]
    target_month = latest_month + 1

    latest_values = history.values

    prediction_features = np.array([[
        latest_values[-1],       # lag1
        latest_values[-2],       # lag2
        latest_values[-3],       # lag3
        target_month.month,
    ]])

    prediction = float(model.predict(prediction_features)[0])

    # Same production behavior:
    prediction = max(0.0, prediction)

    return prediction


# --------------------------------------------------
# 3. Walk-forward evaluation
# --------------------------------------------------

print("Minimum History Experiment")
print("=" * 75)

results = []

for minimum_history in MIN_HISTORY_OPTIONS:

    actuals = []
    predictions = []

    extreme_predictions = 0

    # At each point, use only information available BEFORE
    # the month being predicted.
    for target_index in range(minimum_history, len(monthly)):

        history = monthly.iloc[:target_index]
        actual = float(monthly.iloc[target_index])

        # Use only the most recent N months.
        #
        # This makes each minimum-history option represent
        # the amount of user history used to fit the model.
        history_window = history.iloc[-minimum_history:]

        prediction = predict_next_month(history_window)

        if prediction is None or not np.isfinite(prediction):
            continue

        actuals.append(actual)
        predictions.append(prediction)

        # Simple stability indicator:
        # prediction > 3x recent 3-month average.
        recent_average = float(history_window.iloc[-3:].mean())

        if recent_average > 0 and prediction > (3 * recent_average):
            extreme_predictions += 1

    if len(actuals) < 2:
        continue

    mae = mean_absolute_error(actuals, predictions)
    rmse = np.sqrt(mean_squared_error(actuals, predictions))
    r2 = r2_score(actuals, predictions)

    max_prediction = max(predictions)

    results.append({
        "history": minimum_history,
        "predictions": len(predictions),
        "mae": mae,
        "rmse": rmse,
        "r2": r2,
        "extreme": extreme_predictions,
        "max_prediction": max_prediction,
    })

    print(f"\nMinimum history: {minimum_history} months")
    print(f"Predictions made: {len(predictions)}")
    print(f"MAE: {mae:.2f}")
    print(f"RMSE: {rmse:.2f}")
    print(f"R²: {r2:.4f}")
    print(f"Extreme predictions (>3x recent 3-month avg): {extreme_predictions}")
    print(f"Maximum prediction: {max_prediction:.2f}")


# --------------------------------------------------
# 4. Final comparison
# --------------------------------------------------

print("\n")
print("FINAL COMPARISON")
print("=" * 90)

print(
    f"{'History':<10}"
    f"{'Predictions':<14}"
    f"{'MAE':<12}"
    f"{'RMSE':<12}"
    f"{'R²':<12}"
    f"{'Extreme':<10}"
    f"{'Max Pred':<12}"
)

for result in results:
    print(
        f"{result['history']:<10}"
        f"{result['predictions']:<14}"
        f"{result['mae']:<12.2f}"
        f"{result['rmse']:<12.2f}"
        f"{result['r2']:<12.4f}"
        f"{result['extreme']:<10}"
        f"{result['max_prediction']:<12.2f}"
    )