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


def predict_next(history):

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

    return max(0.0, prediction)


# --------------------------------------------------
# 3. Evaluation helper
# --------------------------------------------------

def evaluate(strategy_name, history_selector):

    actuals = []
    predictions = []
    extreme_count = 0

    # Start after 24 months so ALL strategies are evaluated
    # on exactly the same target months.
    for target_index in range(24, len(monthly)):

        available_history = monthly.iloc[:target_index]

        history = history_selector(available_history)

        prediction = predict_next(history)

        if prediction is None:
            continue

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
        "extreme": extreme_count,
        "max_prediction": max(predictions),
    }


# --------------------------------------------------
# 4. Compare strategies
# --------------------------------------------------

results = []

# Once minimum history is satisfied, use all history available.
results.append(
    evaluate(
        "Expanding / All",
        lambda history: history
    )
)

# Always train only on latest 18 months.
results.append(
    evaluate(
        "Rolling 18",
        lambda history: history.iloc[-18:]
    )
)

# Always train only on latest 24 months.
results.append(
    evaluate(
        "Rolling 24",
        lambda history: history.iloc[-24:]
    )
)


# --------------------------------------------------
# 5. Print results
# --------------------------------------------------

print("TRAINING WINDOW COMPARISON")
print("=" * 90)

print(
    f"{'Strategy':<20}"
    f"{'Predictions':<14}"
    f"{'MAE':<12}"
    f"{'RMSE':<12}"
    f"{'R²':<12}"
    f"{'Extreme':<10}"
    f"{'Max Pred':<12}"
)

for r in results:
    print(
        f"{r['strategy']:<20}"
        f"{r['count']:<14}"
        f"{r['mae']:<12.2f}"
        f"{r['rmse']:<12.2f}"
        f"{r['r2']:<12.4f}"
        f"{r['extreme']:<10}"
        f"{r['max_prediction']:<12.2f}"
    )