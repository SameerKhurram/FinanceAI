from pathlib import Path
import pandas as pd
import matplotlib.pyplot as plt
from sklearn.metrics import mean_absolute_error, mean_squared_error
import numpy as np
from sklearn.linear_model import LinearRegression
from sklearn.metrics import r2_score

from sklearn.ensemble import RandomForestRegressor

# Dataset path
file_path = Path("datasets/Personal_Finance_Dataset.csv")

# Check whether Python can find it
print("Exists:", file_path.exists())
print("Absolute path:", file_path.resolve())

# Load dataset
df = pd.read_csv(file_path)

# Basic information
print("\nShape:", df.shape)

print("\nColumns:")
print(df.columns.tolist())

print("\nFirst 5 rows:")
print(df.head())

print("\nData types:")
print(df.dtypes)


print("\n--- DATA QUALITY CHECKS ---")

# Missing values
print("\nMissing values:")
print(df.isnull().sum())

# Exact duplicate rows
print("\nExact duplicate rows:", df.duplicated().sum())

# Convert Date to datetime
df["Date"] = pd.to_datetime(df["Date"], errors="coerce")

# Invalid dates
print("Invalid dates:", df["Date"].isna().sum())

# Date range
print("Earliest date:", df["Date"].min())
print("Latest date:", df["Date"].max())

# Amount checks
print("\nMinimum amount:", df["Amount"].min())
print("Maximum amount:", df["Amount"].max())
print("Zero amounts:", (df["Amount"] == 0).sum())
print("Negative amounts:", (df["Amount"] < 0).sum())

# Transaction types
print("\nTransaction types:")
print(df["Type"].value_counts())

# Categories
print("\nCategories:")
print(df["Category"].value_counts())




print("\n--- CATEGORY VS TRANSACTION TYPE ---")

category_type = pd.crosstab(df["Category"], df["Type"])
print(category_type)




print("\n--- SALARY LABEL CHECK ---")

salary_rows = df[df["Category"] == "Salary"]

print("Salary transactions:", len(salary_rows))
print("Total Salary amount:", salary_rows["Amount"].sum())

# Create clean expense dataset
expenses = df[
    (df["Type"] == "Expense") &
    (df["Category"] != "Salary")
].copy()

print("\nOriginal Expense rows:", (df["Type"] == "Expense").sum())
print("Clean Expense rows:", len(expenses))
print("Rows removed as Salary:", (df["Type"].eq("Expense") & df["Category"].eq("Salary")).sum())

print("\nTotal original Expense amount:", df.loc[df["Type"] == "Expense", "Amount"].sum())
print("Total clean Expense amount:", expenses["Amount"].sum())





print("\n--- MONTHLY SPENDING ---")

# Create Year-Month from transaction date
expenses["YearMonth"] = expenses["Date"].dt.to_period("M")

# Sum valid expenses for each month
monthly_spending = (
    expenses.groupby("YearMonth")["Amount"]
    .sum()
    .sort_index()
)

print(monthly_spending)

print("\nNumber of months:", len(monthly_spending))

# Check whether any calendar months are missing
full_month_range = pd.period_range(
    start=monthly_spending.index.min(),
    end=monthly_spending.index.max(),
    freq="M"
)

missing_months = full_month_range.difference(monthly_spending.index)

print("Expected months:", len(full_month_range))
print("Missing months:", len(missing_months))

if len(missing_months) > 0:
    print("Missing month list:", list(missing_months))





print("\n--- MONTHLY SPENDING STATISTICS ---")

print("Months:", len(monthly_spending))
print("Mean:", monthly_spending.mean())
print("Median:", monthly_spending.median())
print("Minimum:", monthly_spending.min())
print("Maximum:", monthly_spending.max())
print("Standard deviation:", monthly_spending.std())

# Create a simple chronological index:
# Jan 2020 = 1, Feb 2020 = 2, ..., Dec 2024 = 60
month_index = pd.Series(
    range(1, len(monthly_spending) + 1),
    index=monthly_spending.index
)

time_correlation = month_index.corr(monthly_spending)

print("\nTime vs spending correlation:", time_correlation)





print("\n--- MONTHLY SPENDING CHART ---")

plt.figure(figsize=(12, 6))

plt.plot(
    monthly_spending.index.astype(str),
    monthly_spending.values,
    marker="o"
)

plt.title("Monthly Spending - Selected Dataset")
plt.xlabel("Month")
plt.ylabel("Total Spending")

plt.xticks(rotation=90)
plt.grid(True, alpha=0.3)
plt.tight_layout()

plt.show()





print("\n--- BASELINE EVALUATION: 2024 ---")

# Convert monthly spending Series into a DataFrame
monthly_df = monthly_spending.reset_index()
monthly_df.columns = ["YearMonth", "Actual"]

# Baseline 1:
# Predict each month using the previous month's spending
monthly_df["Previous_Month_Prediction"] = monthly_df["Actual"].shift(1)

# Baseline 2:
# Predict each month using the average of the previous 3 months
monthly_df["Three_Month_Avg_Prediction"] = (
    monthly_df["Actual"].shift(1).rolling(window=3).mean()
)

# Use only 2024 as the test period
test_df = monthly_df[
    monthly_df["YearMonth"].dt.year == 2024
].copy()

print("\n2024 Predictions:")
print(
    test_df[
        [
            "YearMonth",
            "Actual",
            "Previous_Month_Prediction",
            "Three_Month_Avg_Prediction"
        ]
    ].to_string(index=False)
)

# ----- Baseline 1 -----

previous_mae = mean_absolute_error(
    test_df["Actual"],
    test_df["Previous_Month_Prediction"]
)

previous_rmse = np.sqrt(
    mean_squared_error(
        test_df["Actual"],
        test_df["Previous_Month_Prediction"]
    )
)

# ----- Baseline 2 -----

average_mae = mean_absolute_error(
    test_df["Actual"],
    test_df["Three_Month_Avg_Prediction"]
)

average_rmse = np.sqrt(
    mean_squared_error(
        test_df["Actual"],
        test_df["Three_Month_Avg_Prediction"]
    )
)

print("\nPrevious-Month Baseline:")
print("MAE:", previous_mae)
print("RMSE:", previous_rmse)

print("\n3-Month Moving Average Baseline:")
print("MAE:", average_mae)
print("RMSE:", average_rmse)





print("\n--- LINEAR REGRESSION: TIME INDEX ONLY ---")

# Create month numbers:
# Jan 2020 = 1, Feb 2020 = 2, ..., Dec 2024 = 60
monthly_df["Month_Index"] = range(1, len(monthly_df) + 1)

# Training data = 2020 to 2023
train_df = monthly_df[
    monthly_df["YearMonth"].dt.year < 2024
].copy()

# Testing data = 2024
lr_test_df = monthly_df[
    monthly_df["YearMonth"].dt.year == 2024
].copy()

# X = input feature
# y = value we want to predict
X_train = train_df[["Month_Index"]]
y_train = train_df["Actual"]

X_test = lr_test_df[["Month_Index"]]
y_test = lr_test_df["Actual"]

# Create and train the model
model = LinearRegression()
model.fit(X_train, y_train)

# Predict 2024
predictions = model.predict(X_test)

lr_test_df["LR_Prediction"] = predictions

print("\nTraining months:", len(train_df))
print("Testing months:", len(lr_test_df))

print("\nModel coefficient:", model.coef_[0])
print("Model intercept:", model.intercept_)

print("\n2024 Linear Regression Predictions:")
print(
    lr_test_df[
        ["YearMonth", "Actual", "LR_Prediction"]
    ].to_string(index=False)
)

# Evaluation
lr_mae = mean_absolute_error(
    y_test,
    predictions
)

lr_rmse = np.sqrt(
    mean_squared_error(
        y_test,
        predictions
    )
)

lr_r2 = r2_score(
    y_test,
    predictions
)

print("\nLinear Regression Results:")
print("MAE:", lr_mae)
print("RMSE:", lr_rmse)
print("R²:", lr_r2)





print("\n--- LINEAR REGRESSION: HISTORICAL SPENDING FEATURES ---")

# Create a fresh DataFrame
feature_df = monthly_spending.reset_index()
feature_df.columns = ["YearMonth", "Actual"]

# Historical spending features
feature_df["Previous_Month"] = feature_df["Actual"].shift(1)
feature_df["Two_Months_Ago"] = feature_df["Actual"].shift(2)
feature_df["Three_Months_Ago"] = feature_df["Actual"].shift(3)

feature_df["Three_Month_Avg"] = (
    feature_df["Actual"].shift(1).rolling(window=3).mean()
)

# First 3 rows cannot have all historical features
feature_df = feature_df.dropna().copy()

# Same chronological split
train_feature_df = feature_df[
    feature_df["YearMonth"].dt.year < 2024
].copy()

test_feature_df = feature_df[
    feature_df["YearMonth"].dt.year == 2024
].copy()

features = [
    "Previous_Month",
    "Two_Months_Ago",
    "Three_Months_Ago",
    "Three_Month_Avg"
]

X_train_features = train_feature_df[features]
y_train_features = train_feature_df["Actual"]

X_test_features = test_feature_df[features]
y_test_features = test_feature_df["Actual"]

# Train Linear Regression
history_model = LinearRegression()

history_model.fit(
    X_train_features,
    y_train_features
)

# Predict 2024
history_predictions = history_model.predict(
    X_test_features
)

test_feature_df["LR_History_Prediction"] = history_predictions

print("\nTraining observations:", len(train_feature_df))
print("Testing observations:", len(test_feature_df))

print("\nModel coefficients:")
for feature, coefficient in zip(features, history_model.coef_):
    print(feature, ":", coefficient)

print("Intercept:", history_model.intercept_)

print("\n2024 Predictions:")
print(
    test_feature_df[
        ["YearMonth", "Actual", "LR_History_Prediction"]
    ].to_string(index=False)
)

# Evaluation
history_mae = mean_absolute_error(
    y_test_features,
    history_predictions
)

history_rmse = np.sqrt(
    mean_squared_error(
        y_test_features,
        history_predictions
    )
)

history_r2 = r2_score(
    y_test_features,
    history_predictions
)

print("\nHistorical-Feature Linear Regression Results:")
print("MAE:", history_mae)
print("RMSE:", history_rmse)
print("R²:", history_r2)





print("\n--- LINEAR REGRESSION: LAGS + CALENDAR MONTH ---")

# Fresh DataFrame
calendar_df = monthly_spending.reset_index()
calendar_df.columns = ["YearMonth", "Actual"]

# Previous spending features
calendar_df["Previous_Month"] = calendar_df["Actual"].shift(1)
calendar_df["Two_Months_Ago"] = calendar_df["Actual"].shift(2)
calendar_df["Three_Months_Ago"] = calendar_df["Actual"].shift(3)

# Calendar month: January=1 ... December=12
calendar_df["Calendar_Month"] = calendar_df["YearMonth"].dt.month

# Remove first 3 rows because lag values are unavailable
calendar_df = calendar_df.dropna().copy()

# Same chronological split
train_calendar_df = calendar_df[
    calendar_df["YearMonth"].dt.year < 2024
].copy()

test_calendar_df = calendar_df[
    calendar_df["YearMonth"].dt.year == 2024
].copy()

features_calendar = [
    "Previous_Month",
    "Two_Months_Ago",
    "Three_Months_Ago",
    "Calendar_Month"
]

X_train_calendar = train_calendar_df[features_calendar]
y_train_calendar = train_calendar_df["Actual"]

X_test_calendar = test_calendar_df[features_calendar]
y_test_calendar = test_calendar_df["Actual"]

# Train model
calendar_model = LinearRegression()

calendar_model.fit(
    X_train_calendar,
    y_train_calendar
)

# Predict 2024
calendar_predictions = calendar_model.predict(
    X_test_calendar
)

test_calendar_df["LR_Calendar_Prediction"] = calendar_predictions

print("\nTraining observations:", len(train_calendar_df))
print("Testing observations:", len(test_calendar_df))

print("\nModel coefficients:")
for feature, coefficient in zip(
    features_calendar,
    calendar_model.coef_
):
    print(feature, ":", coefficient)

print("Intercept:", calendar_model.intercept_)

print("\n2024 Predictions:")
print(
    test_calendar_df[
        ["YearMonth", "Actual", "LR_Calendar_Prediction"]
    ].to_string(index=False)
)

# Evaluation
calendar_mae = mean_absolute_error(
    y_test_calendar,
    calendar_predictions
)

calendar_rmse = np.sqrt(
    mean_squared_error(
        y_test_calendar,
        calendar_predictions
    )
)

calendar_r2 = r2_score(
    y_test_calendar,
    calendar_predictions
)

print("\nLag + Calendar Linear Regression Results:")
print("MAE:", calendar_mae)
print("RMSE:", calendar_rmse)
print("R²:", calendar_r2)





print("\n--- WALK-FORWARD EVALUATION ---")

# Prepare monthly data
walk_df = monthly_spending.reset_index()
walk_df.columns = ["YearMonth", "Actual"]

walk_df["Month_Index"] = range(1, len(walk_df) + 1)

walk_df["Previous_Month"] = walk_df["Actual"].shift(1)
walk_df["Two_Months_Ago"] = walk_df["Actual"].shift(2)
walk_df["Three_Months_Ago"] = walk_df["Actual"].shift(3)

walk_df["Calendar_Month"] = walk_df["YearMonth"].dt.month

# We will test Jan 2022 -> Dec 2024
test_start = pd.Period("2022-01", freq="M")

results = []

for i in range(len(walk_df)):

    target_month = walk_df.loc[i, "YearMonth"]

    if target_month < test_start:
        continue

    # Everything BEFORE the target month is training data
    train = walk_df.iloc[:i].copy()

    # Current month is unseen test data
    test_row = walk_df.iloc[[i]].copy()

    # -------------------------
    # Model 1: Time only
    # -------------------------

    time_model = LinearRegression()

    time_model.fit(
        train[["Month_Index"]],
        train["Actual"]
    )

    time_prediction = time_model.predict(
        test_row[["Month_Index"]]
    )[0]

    # -------------------------
    # Model 2: Historical lags
    # -------------------------

    lag_train = train.dropna(
        subset=[
            "Previous_Month",
            "Two_Months_Ago",
            "Three_Months_Ago"
        ]
    )

    lag_features = [
        "Previous_Month",
        "Two_Months_Ago",
        "Three_Months_Ago"
    ]

    lag_model = LinearRegression()

    lag_model.fit(
        lag_train[lag_features],
        lag_train["Actual"]
    )

    lag_prediction = lag_model.predict(
        test_row[lag_features]
    )[0]

    # -------------------------
    # Model 3: Lags + Calendar
    # -------------------------

    calendar_features = [
        "Previous_Month",
        "Two_Months_Ago",
        "Three_Months_Ago",
        "Calendar_Month"
    ]

    calendar_model_walk = LinearRegression()

    calendar_model_walk.fit(
        lag_train[calendar_features],
        lag_train["Actual"]
    )

    calendar_prediction = calendar_model_walk.predict(
        test_row[calendar_features]
    )[0]

    results.append({
        "YearMonth": target_month,
        "Actual": test_row["Actual"].iloc[0],
        "Time_Only": time_prediction,
        "Lags": lag_prediction,
        "Lags_Calendar": calendar_prediction
    })


walk_results = pd.DataFrame(results)

print("\nNumber of walk-forward predictions:", len(walk_results))

print("\nFirst 5 predictions:")
print(walk_results.head().to_string(index=False))

print("\nLast 5 predictions:")
print(walk_results.tail().to_string(index=False))


# Evaluation function
def evaluate_walk_model(actual, predicted):

    mae = mean_absolute_error(actual, predicted)

    rmse = np.sqrt(
        mean_squared_error(actual, predicted)
    )

    r2 = r2_score(actual, predicted)

    return mae, rmse, r2


print("\nWalk-Forward Results:")

for model_name in [
    "Time_Only",
    "Lags",
    "Lags_Calendar"
]:

    mae, rmse, r2 = evaluate_walk_model(
        walk_results["Actual"],
        walk_results[model_name]
    )

    print(f"\n{model_name}:")
    print("MAE:", mae)
    print("RMSE:", rmse)
    print("R²:", r2)





    print("\n--- WALK-FORWARD BASELINE COMPARISON ---")

baseline_walk_df = monthly_spending.reset_index()
baseline_walk_df.columns = ["YearMonth", "Actual"]

# Baseline 1:
# Predict current month using previous month's actual spending
baseline_walk_df["Previous_Month_Baseline"] = (
    baseline_walk_df["Actual"].shift(1)
)

# Baseline 2:
# Predict current month using average of previous 3 actual months
baseline_walk_df["Three_Month_Avg_Baseline"] = (
    baseline_walk_df["Actual"]
    .shift(1)
    .rolling(window=3)
    .mean()
)

# Use exactly the same test period:
# Jan 2022 -> Dec 2024
baseline_test = baseline_walk_df[
    baseline_walk_df["YearMonth"] >= pd.Period("2022-01", freq="M")
].copy()

print("\nNumber of baseline predictions:", len(baseline_test))

# Previous-month baseline
previous_mae = mean_absolute_error(
    baseline_test["Actual"],
    baseline_test["Previous_Month_Baseline"]
)

previous_rmse = np.sqrt(
    mean_squared_error(
        baseline_test["Actual"],
        baseline_test["Previous_Month_Baseline"]
    )
)

previous_r2 = r2_score(
    baseline_test["Actual"],
    baseline_test["Previous_Month_Baseline"]
)

# 3-month average baseline
average_mae = mean_absolute_error(
    baseline_test["Actual"],
    baseline_test["Three_Month_Avg_Baseline"]
)

average_rmse = np.sqrt(
    mean_squared_error(
        baseline_test["Actual"],
        baseline_test["Three_Month_Avg_Baseline"]
    )
)

average_r2 = r2_score(
    baseline_test["Actual"],
    baseline_test["Three_Month_Avg_Baseline"]
)

print("\nPrevious-Month Baseline:")
print("MAE:", previous_mae)
print("RMSE:", previous_rmse)
print("R²:", previous_r2)

print("\n3-Month Average Baseline:")
print("MAE:", average_mae)
print("RMSE:", average_rmse)
print("R²:", average_r2)


# Final comparison with the Linear Regression results
print("\n--- FINAL 36-MONTH COMPARISON ---")

comparison = pd.DataFrame({
    "Method": [
        "Previous Month Baseline",
        "3-Month Average Baseline",
        "Time-Only Linear Regression",
        "Lags Linear Regression",
        "Lags + Calendar Linear Regression"
    ],

    "MAE": [
        previous_mae,
        average_mae,
        3697.7001427153486,
        3871.308904424947,
        3863.6406034430597
    ],

    "RMSE": [
        previous_rmse,
        average_rmse,
        4717.122145108909,
        4808.665634197191,
        4653.593490193359
    ],

    "R2": [
        previous_r2,
        average_r2,
        -0.2002629207919171,
        -0.2473011006915855,
        -0.16815112710210656
    ]
})

print(comparison.to_string(index=False))










print("\n--- RANDOM FOREST: WALK-FORWARD EVALUATION ---")

# Prepare data
rf_df = monthly_spending.reset_index()
rf_df.columns = ["YearMonth", "Actual"]

# Historical spending features
rf_df["Previous_Month"] = rf_df["Actual"].shift(1)
rf_df["Two_Months_Ago"] = rf_df["Actual"].shift(2)
rf_df["Three_Months_Ago"] = rf_df["Actual"].shift(3)

# Calendar month
rf_df["Calendar_Month"] = rf_df["YearMonth"].dt.month

rf_features = [
    "Previous_Month",
    "Two_Months_Ago",
    "Three_Months_Ago",
    "Calendar_Month"
]

# Same test period as before
rf_test_start = pd.Period("2022-01", freq="M")

rf_results = []

for i in range(len(rf_df)):

    target_month = rf_df.loc[i, "YearMonth"]

    if target_month < rf_test_start:
        continue

    # Only use months before the target month for training
    rf_train = rf_df.iloc[:i].copy()

    # Remove early rows where lag features do not exist
    rf_train = rf_train.dropna(subset=rf_features)

    # Current unseen month
    rf_test_row = rf_df.iloc[[i]].copy()

    # Create Random Forest
    rf_model = RandomForestRegressor(
        n_estimators=200,
        random_state=42
    )

    # Train
    rf_model.fit(
        rf_train[rf_features],
        rf_train["Actual"]
    )

    # Predict
    rf_prediction = rf_model.predict(
        rf_test_row[rf_features]
    )[0]

    rf_results.append({
        "YearMonth": target_month,
        "Actual": rf_test_row["Actual"].iloc[0],
        "RF_Prediction": rf_prediction
    })


rf_results_df = pd.DataFrame(rf_results)

print("\nNumber of walk-forward predictions:", len(rf_results_df))

print("\nFirst 5 predictions:")
print(
    rf_results_df.head().to_string(index=False)
)

print("\nLast 5 predictions:")
print(
    rf_results_df.tail().to_string(index=False)
)

# Evaluation
rf_mae = mean_absolute_error(
    rf_results_df["Actual"],
    rf_results_df["RF_Prediction"]
)

rf_rmse = np.sqrt(
    mean_squared_error(
        rf_results_df["Actual"],
        rf_results_df["RF_Prediction"]
    )
)

rf_r2 = r2_score(
    rf_results_df["Actual"],
    rf_results_df["RF_Prediction"]
)

print("\nRandom Forest Results:")
print("MAE:", rf_mae)
print("RMSE:", rf_rmse)
print("R²:", rf_r2)





print("\n--- LINEAR REGRESSION: LAGS + ONE-HOT CALENDAR MONTH ---")

# Prepare monthly data
onehot_df = monthly_spending.reset_index()
onehot_df.columns = ["YearMonth", "Actual"]

# Lag features
onehot_df["Previous_Month"] = onehot_df["Actual"].shift(1)
onehot_df["Two_Months_Ago"] = onehot_df["Actual"].shift(2)
onehot_df["Three_Months_Ago"] = onehot_df["Actual"].shift(3)

# Calendar month
onehot_df["Calendar_Month"] = onehot_df["YearMonth"].dt.month

# Create one-hot month columns
month_dummies = pd.get_dummies(
    onehot_df["Calendar_Month"],
    prefix="Month",
    dtype=int
)

onehot_df = pd.concat(
    [onehot_df, month_dummies],
    axis=1
)

# Lag features
lag_features_onehot = [
    "Previous_Month",
    "Two_Months_Ago",
    "Three_Months_Ago"
]

# Use January as the reference month.
# Therefore Month_1 is intentionally excluded.
month_features = [
    f"Month_{month}"
    for month in range(2, 13)
]

onehot_features = lag_features_onehot + month_features

# Same test period
onehot_test_start = pd.Period("2022-01", freq="M")

onehot_results = []

for i in range(len(onehot_df)):

    target_month = onehot_df.loc[i, "YearMonth"]

    if target_month < onehot_test_start:
        continue

    # Use only historical months for training
    onehot_train = onehot_df.iloc[:i].copy()

    onehot_train = onehot_train.dropna(
        subset=lag_features_onehot
    )

    # Current unseen month
    onehot_test_row = onehot_df.iloc[[i]].copy()

    # Create and train model
    onehot_model = LinearRegression()

    onehot_model.fit(
        onehot_train[onehot_features],
        onehot_train["Actual"]
    )

    # Predict current month
    onehot_prediction = onehot_model.predict(
        onehot_test_row[onehot_features]
    )[0]

    onehot_results.append({
        "YearMonth": target_month,
        "Actual": onehot_test_row["Actual"].iloc[0],
        "OneHot_Prediction": onehot_prediction
    })


onehot_results_df = pd.DataFrame(onehot_results)

print(
    "\nNumber of walk-forward predictions:",
    len(onehot_results_df)
)

print("\nFirst 5 predictions:")
print(
    onehot_results_df.head().to_string(index=False)
)

print("\nLast 5 predictions:")
print(
    onehot_results_df.tail().to_string(index=False)
)

# Evaluate
onehot_mae = mean_absolute_error(
    onehot_results_df["Actual"],
    onehot_results_df["OneHot_Prediction"]
)

onehot_rmse = np.sqrt(
    mean_squared_error(
        onehot_results_df["Actual"],
        onehot_results_df["OneHot_Prediction"]
    )
)

onehot_r2 = r2_score(
    onehot_results_df["Actual"],
    onehot_results_df["OneHot_Prediction"]
)

print("\nOne-Hot Calendar Linear Regression Results:")
print("MAE:", onehot_mae)
print("RMSE:", onehot_rmse)
print("R²:", onehot_r2)