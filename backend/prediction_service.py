"""Per-request, per-user monthly spending prediction logic."""

import math
import re
from datetime import date

from sklearn.linear_model import LinearRegression


MIN_HISTORY_MONTHS = 18
# Gaps can leave too few genuine lag examples even after 18 observed months.
MIN_TRAINING_SAMPLES = 3
MAX_HISTORY_MONTHS = 120
MONTH_PATTERN = re.compile(r"[0-9]{4}-(0[1-9]|1[0-2])\Z")


class PredictionError(Exception):
    def __init__(self, code, message, http_status=422, **details):
        super().__init__(message)
        self.code = code
        self.message = message
        self.http_status = http_status
        self.details = details

    def response(self):
        status = "insufficient_history" if self.code == "INSUFFICIENT_HISTORY" else "error"
        return {"status": status, "code": self.code, "message": self.message, **self.details}


def month_index(month):
    return month.year * 12 + month.month - 1


def next_month(month):
    return date(month.year + (month.month == 12), month.month % 12 + 1, 1)


def validate_history(payload, today=None):
    if not isinstance(payload, dict) or "monthly_spending" not in payload:
        raise PredictionError("INVALID_REQUEST", "monthly_spending is required.", 400)
    entries = payload["monthly_spending"]
    if not isinstance(entries, list):
        raise PredictionError("INVALID_REQUEST", "monthly_spending must be a list.", 400)
    if len(entries) > MAX_HISTORY_MONTHS:
        raise PredictionError("INVALID_REQUEST", "At most 120 monthly entries are accepted.", 400)
    current = today or date.today()
    current_month = date(current.year, current.month, 1)
    history = {}
    for entry in entries:
        if not isinstance(entry, dict):
            raise PredictionError("INVALID_REQUEST", "Each monthly entry must be an object.", 400)
        if set(entry) != {"month", "amount"}:
            raise PredictionError("INVALID_REQUEST", "Each monthly entry must contain only month and amount.", 400)
        label = entry.get("month")
        if not isinstance(label, str) or not MONTH_PATTERN.fullmatch(label):
            raise PredictionError("INVALID_MONTH", "Month must use exact YYYY-MM format.")
        try:
            month = date(int(label[:4]), int(label[5:]), 1)
        except ValueError:
            raise PredictionError("INVALID_MONTH", "Month must be a real calendar month.") from None
        if month in history:
            raise PredictionError("DUPLICATE_MONTH", "Each month may appear only once.")
        if month >= current_month:
            raise PredictionError(
                "INCOMPLETE_OR_FUTURE_MONTH",
                "Historical months must be completed before the current calendar month.",
            )
        amount = entry.get("amount")
        try:
            valid_amount = (
                not isinstance(amount, bool)
                and isinstance(amount, (int, float))
                and math.isfinite(amount)
                and amount >= 0
            )
        except (OverflowError, ValueError):
            valid_amount = False
        if not valid_amount:
            raise PredictionError("INVALID_AMOUNT", "Amount must be a finite, non-negative number.")
        history[month] = float(amount)
    return sorted(history.items())


def build_training_rows(history):
    """Return X and y using only three actual, adjacent predecessor months."""
    amounts = dict(history)
    features, targets = [], []
    for month, amount in history:
        index = month_index(month)
        previous = [date((index - step) // 12, (index - step) % 12 + 1, 1) for step in (1, 2, 3)]
        if all(prior in amounts for prior in previous):
            features.append([*(amounts[prior] for prior in previous), month.month])
            targets.append(amount)
    return features, targets


def predict_next_month(payload, today=None):
    history = validate_history(payload, today=today)
    if len(history) < MIN_HISTORY_MONTHS:
        raise PredictionError(
            "INSUFFICIENT_HISTORY", "At least 18 completed months are required.",
            required_months=MIN_HISTORY_MONTHS, available_months=len(history),
        )
    latest = history[-1][0]
    amounts = dict(history)
    index = month_index(latest)
    lag_months = [date((index - step) // 12, (index - step) % 12 + 1, 1) for step in (0, 1, 2)]
    if not all(month in amounts for month in lag_months):
        raise PredictionError("NON_CONSECUTIVE_LATEST_MONTHS", "The latest three historical months must be consecutive.")
    features, targets = build_training_rows(history)
    if len(features) < MIN_TRAINING_SAMPLES:
        raise PredictionError(
            "INSUFFICIENT_TRAINING_SAMPLES", "Too few complete three-month lag examples are available.",
            required_samples=MIN_TRAINING_SAMPLES, available_samples=len(features),
        )
    target_month = next_month(latest)
    prediction_features = [[*(amounts[month] for month in lag_months), target_month.month]]
    try:
        raw = float(LinearRegression().fit(features, targets).predict(prediction_features)[0])
        if not math.isfinite(raw):
            raise ValueError("Non-finite prediction")
    except Exception:
        raise PredictionError("PREDICTION_FAILED", "Unable to generate a prediction right now.", 500) from None
    recent_average = amounts[lag_months[0]] / 2 + amounts[lag_months[1]] / 2
    if not math.isfinite(recent_average):
        raise PredictionError("PREDICTION_FAILED", "Unable to generate a prediction right now.", 500)
    final_prediction = raw if recent_average * 0.5 <= raw <= recent_average * 2 else recent_average
    return {
        "status": "success",
        "target_month": target_month.strftime("%Y-%m"),
        "predicted_spending": round(final_prediction, 2),
        "history_months": len(history),
        "training_samples": len(features),
        "model": "linear_regression",
        "disclaimer": "Prediction is an estimate based on historical spending.",
    }
