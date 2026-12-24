"""Grounded explanations from validated aggregates and approved language."""
import json
import os

import requests

from chat_intent_service import CATEGORIES, valid_period
from chat_service import GROQ_URL, _bounded_timeout, _pkr
from financial_summary import validate_summary

MODES = {"change", "focus", "budget", "save", "pattern", "situation", "reduce"}

# These suggestions are general actions, selected only when relevant data exists.
SUGGESTIONS = {
    "review_category": "Review the purchases in that category to see which costs were essential and which could wait.",
    "set_limit": "Consider setting a realistic category limit and checking it regularly.",
    "review_bills": "Review recurring bills and subscriptions for costs you no longer need.",
    "save_surplus": "If your cash flow allows it, consider setting aside part of the surplus for savings.",
    "reduce_shortfall": "Review flexible expenses first and look for a manageable way to close the shortfall.",
    "track": "Keep recording expenses consistently so future comparisons are more informative.",
    "adjust_budget": "Review the categories over their limits and adjust future limits to fit essential spending.",
    "check_budget": "Check spending against each budget during the month and adjust discretionary purchases when needed.",
}
CONVERSATIONAL = {
    "review_category": "A useful first step is to review the purchases in that category and decide which could wait.",
    "set_limit": "Try setting a realistic limit for the category and checking in on it regularly.",
    "review_bills": "It may help to review recurring bills and subscriptions for anything you no longer need.",
    "save_surplus": "If your cash flow allows, you could set aside part of the surplus for savings.",
    "reduce_shortfall": "Start by reviewing flexible expenses to see how you could reduce the shortfall.",
    "track": "Keeping your expense records up to date will make future comparisons more useful.",
    "adjust_budget": "For future months, review overspent categories and set limits that reflect essential costs.",
    "check_budget": "Check each budget as the month progresses so you can adjust flexible spending early.",
}


def validate_request(value):
    fields = {"mode", "summary", "comparison_summary", "category", "detail", "reference_date"}
    if not isinstance(value, dict) or set(value) != fields:
        raise ValueError("Invalid explanation request")
    mode, category = value["mode"], value["category"]
    if (not isinstance(mode, str) or mode not in MODES or
            (category is not None and (not isinstance(category, str) or category not in CATEGORIES)) or
            type(value["detail"]) is not bool or
            not valid_period(value["summary"].get("period") if isinstance(value["summary"], dict) else None,
                             value["reference_date"])):
        raise ValueError("Invalid explanation parameters")
    summary = validate_summary(value["summary"])
    other = value["comparison_summary"]
    if mode == "change":
        if not isinstance(other, dict) or not valid_period(other.get("period"), value["reference_date"]):
            raise ValueError("Comparison month required")
        other = validate_summary(other)
        if not (len(summary["period"]) == 7 and len(other["period"]) == 7 and
                other["period"] < summary["period"]):
            raise ValueError("Invalid comparison period")
    elif other is not None:
        raise ValueError("Unexpected comparison")
    # Monthly summaries must be explicit calendar months.
    if len(summary["period"]) != 7 or not valid_period(summary["period"], value["reference_date"]):
        raise ValueError("Invalid month")
    return mode, summary, other, category, value["detail"]


def _spending(summary, category):
    section = summary.get("expenses_by_category" if category else "cash_flow")
    if not section or section["state"] not in {"available", "noRecords"}:
        return None
    if category:
        return next((row["amount"] for row in section["items"] if row["category"] == category), 0)
    return section["expenses"]


def _evidence(mode, summary, other, category):
    """Return authoritative text and eligible suggestion IDs. No model arithmetic."""
    period = summary["period"]
    cash = summary.get("cash_flow")
    cats = summary.get("expenses_by_category")
    budgets = summary.get("budgets")
    if mode == "change":
        a, b = _spending(summary, category), _spending(other, category)
        if a is None or b is None:
            return None, []
        scope = f"{category} spending" if category else "Recorded spending"
        if a == b:
            fact = f"{scope} was {_pkr(a)} in both {period} and {other['period']}."
        else:
            direction = "rose" if a > b else "fell"
            fact = (f"{scope} {direction} by {_pkr(abs(a-b))}, from {_pkr(b)} in "
                    f"{other['period']} to {_pkr(a)} in {period}.")
        return fact + " These totals show the change, but cannot establish its cause.", ["review_category", "track"] if category else ["track", "review_bills"]
    if mode == "budget":
        if not budgets or budgets["state"] == "unavailable":
            return None, []
        if not budgets["items"]:
            return f"No budgets were recorded for {period}.", ["set_limit", "check_budget"]
        items = budgets["items"]
        if category:
            items = [row for row in items if row["category"] == category]
            if not items:
                return f"No {category} budget was recorded for {period}.", ["set_limit", "check_budget"]
        worst = max(items, key=lambda row: row["spent"] / row["limit"])
        balance = worst["remaining_budget"]
        status = f"over by {_pkr(-balance)}" if balance < 0 else f"with {_pkr(balance)} remaining"
        return (f"{worst['category']} used the largest share of its budget in {period}: "
                f"{_pkr(worst['spent'])} of {_pkr(worst['limit'])}, {status}.",
                ["adjust_budget", "check_budget"] if balance < 0 else ["check_budget", "set_limit"])
    if mode in {"focus", "pattern", "reduce"}:
        if not cats or cats["state"] == "unavailable":
            return None, []
        items = cats["items"]
        if category:
            amount = _spending(summary, category)
            if amount is None:
                return None, []
            return (f"Recorded {category} spending in {period} was {_pkr(amount)}.",
                    ["review_category", "set_limit"] if amount else ["track", "set_limit"])
        if not items:
            return f"No expenses were recorded for {period}.", ["track"]
        highest = max(items, key=lambda row: row["amount"])
        return (f"{highest['category']} was the largest recorded spending category in {period}, "
                f"at {_pkr(highest['amount'])}.",
                ["review_category", "set_limit", "review_bills"] if highest["category"] == "Bills"
                else ["review_category", "set_limit"])
    if mode in {"save", "situation"}:
        if not cash or cash["state"] == "unavailable":
            return None, []
        if cash["state"] == "noRecords":
            return f"No transactions were recorded for {period}, so there is no cash-flow pattern to explain.", ["track"]
        surplus = cash["surplus"]
        fact = (f"In {period}, recorded income was {_pkr(cash['income'])} and spending was "
                f"{_pkr(cash['expenses'])}. The {'deficit' if surplus < 0 else 'surplus'} was {_pkr(abs(surplus))}.")
        return fact, (["save_surplus", "check_budget"] if surplus > 0
                      else ["reduce_shortfall", "check_budget"] if surplus < 0
                      else ["check_budget", "track"])
    return None, []


class FinancialExplanationService:
    def __init__(self, *, http_client=None, api_key=None, model=None, timeout=None):
        self._http = http_client or requests
        self._key = api_key if api_key is not None else os.getenv("GROQ_API_KEY", "")
        self._model = model or os.getenv("GROQ_CHAT_MODEL", "openai/gpt-oss-120b")
        self._timeout = min(_bounded_timeout(timeout), 8)

    def explain(self, payload):
        mode, summary, other, category, detail = validate_request(payload)
        fact, suggestions = _evidence(mode, summary, other, category)
        if fact is None:
            return "The financial data needed for this explanation is unavailable. Please check your records and try again."
        # The model receives only eligible suggestion IDs and the requested style.
        # It cannot supply factual claims, amounts, or arbitrary text.
        selected = suggestions[:2 if detail else 1] if mode != "change" or detail else []
        style = "direct"
        if self._key.strip() and suggestions:
            schema = {"type": "object", "additionalProperties": False,
                      "properties": {"suggestion": {"type": "string", "enum": suggestions},
                                     "extra": {"type": ["string", "null"]},
                                     "style": {"type": "string", "enum": ["direct", "conversational"]}},
                      "required": ["suggestion", "extra", "style"]}
            try:
                response = self._http.post(GROQ_URL,
                    headers={"Authorization": "Bearer " + self._key, "Content-Type": "application/json"},
                    json={"model": self._model, "temperature": 0, "max_completion_tokens": 256,
                          "include_reasoning": False,
                          "response_format": {"type": "json_object"},
                          "messages": [
                              {"role": "system", "content": "Select the most useful approved suggestion and a natural tone for this financial explanation. Return only JSON matching " + json.dumps(schema) + ". Set extra to null unless detail is requested; then use a different approved suggestion or null."},
                              {"role": "user", "content": json.dumps({"mode": mode, "detail": detail,
                                                                    "eligible": suggestions})}]},
                    timeout=self._timeout)
                if 200 <= response.status_code < 300:
                    raw = response.json()["choices"][0]["message"]["content"]
                    if isinstance(raw, str) and len(raw) <= 512:
                        result = json.loads(raw)
                        if (isinstance(result, dict) and set(result) == {"suggestion", "extra", "style"} and
                                result["suggestion"] in suggestions and
                                result["style"] in {"direct", "conversational"} and
                                (result["extra"] is None or result["extra"] in suggestions)):
                            style = result["style"]
                            selected = [result["suggestion"]] if mode != "change" or detail else []
                            if detail and result["extra"] and result["extra"] not in selected:
                                selected.append(result["extra"])
            except (requests.RequestException, ValueError, TypeError, KeyError, IndexError):
                pass
        language = CONVERSATIONAL if style == "conversational" else SUGGESTIONS
        return " ".join([fact] + [language[key] for key in selected])
