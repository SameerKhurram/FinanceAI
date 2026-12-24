"""Validation and data minimization for client-calculated finance summaries."""

import math
import re


class SummaryValidationError(ValueError):
    pass


_AMOUNT_LIMIT = 1_000_000_000_000
_PERIOD = re.compile(r"^[0-9]{4}-(0[1-9]|1[0-2])$")
_CASH_STATES = {"available", "noRecords", "unavailable"}
_GOAL_STATES = _CASH_STATES | {"partial"}
_CATEGORIES = {"Food", "Travel", "Shopping", "Bills", "Health", "Education",
               "Entertainment", "Transfer", "Other", "Uncategorized"}


def validate_summary(value):
    """Return a fresh allowlisted summary or raise SummaryValidationError."""
    if not isinstance(value, dict):
        _fail("Summary must be an object.")
    _keys(value, {"currency", "period", "cash_flow", "expenses_by_category", "budgets", "savings_goals"})
    if value.get("currency") != "PKR":
        _fail("Summary currency must be PKR.")
    period = value.get("period")
    if not isinstance(period, str) or not _PERIOD.fullmatch(period) or period[:4] == "0000":
        _fail("Summary period must use YYYY-MM.")

    clean = {"currency": "PKR", "period": period}
    if "cash_flow" in value:
        clean["cash_flow"] = _cash_flow(value["cash_flow"])
    if "expenses_by_category" in value:
        clean["expenses_by_category"] = _category_section(value["expenses_by_category"])
    if "budgets" in value:
        clean["budgets"] = _budget_section(value["budgets"])
    if "savings_goals" in value:
        clean["savings_goals"] = _goal_section(value["savings_goals"])
    return clean


def _cash_flow(value):
    if not isinstance(value, dict):
        _fail("cash_flow must be an object.")
    _keys(value, {"state", "income", "expenses", "surplus"})
    state = value.get("state")
    if not isinstance(state, str) or state not in _CASH_STATES:
        _fail("Invalid cash_flow state.")
    result = {"state": state}
    for field in ("income", "expenses", "surplus"):
        amount = value.get(field)
        if state == "unavailable":
            if amount is not None:
                _fail("Unavailable cash_flow amounts must be null.")
            result[field] = None
        else:
            result[field] = _number(amount, field, signed=(field == "surplus"))
    if state == "noRecords" and any(result[key] != 0 for key in ("income", "expenses", "surplus")):
        _fail("noRecords cash_flow amounts must be zero.")
    if state == "available" and abs(result["income"] - result["expenses"] - result["surplus"]) > 0.02:
        _fail("cash_flow surplus does not match income and expenses.")
    return result


def _category_section(value):
    if not isinstance(value, dict):
        _fail("expenses_by_category must be an object.")
    _keys(value, {"state", "items"})
    state, items = value.get("state"), value.get("items")
    if not isinstance(state, str) or state not in _CASH_STATES:
        _fail("Invalid expenses_by_category state.")
    if not isinstance(items, list) or len(items) > 20:
        _fail("Invalid category items.")
    if state == "available" and not items or state != "available" and items:
        _fail("Category items do not match the section state.")
    clean = []
    seen = set()
    for item in items:
        if not isinstance(item, dict):
            _fail("Category item must be an object.")
        _keys(item, {"category", "amount"})
        category = _category(item.get("category"))
        if category in seen:
            _fail("Duplicate expense category.")
        seen.add(category)
        amount = _number(item.get("amount"), "category amount")
        if amount <= 0:
            _fail("Category amount must be positive.")
        clean.append({"category": category, "amount": amount})
    return {"state": state, "items": clean}


def _budget_section(value):
    if not isinstance(value, dict):
        _fail("budgets must be an object.")
    _keys(value, {"state", "items"})
    state, items = value.get("state"), value.get("items")
    if not isinstance(state, str) or state not in _CASH_STATES:
        _fail("Invalid budgets state.")
    if not isinstance(items, list) or len(items) > 50:
        _fail("Invalid budget items.")
    if state == "available" and not items or state != "available" and items:
        _fail("Budget items do not match the section state.")
    clean = []
    seen = set()
    for item in items:
        if not isinstance(item, dict):
            _fail("Budget item must be an object.")
        _keys(item, {"category", "limit", "spent", "remaining_budget", "status"})
        status = item.get("status")
        if not isinstance(status, str) or status not in {"onTrack", "nearLimit", "limitReached", "exceeded"}:
            _fail("Invalid budget status.")
        limit = _number(item.get("limit"), "budget limit")
        if limit <= 0:
            _fail("Budget limit must be positive.")
        spent = _number(item.get("spent"), "budget spending")
        remaining = _number(item.get("remaining_budget"), "remaining budget", signed=True)
        if abs((limit - spent) - remaining) > 0.02:
            _fail("Budget remaining amount does not match limit and spending.")
        category = _category(item.get("category"))
        if category in seen:
            _fail("Duplicate budget category.")
        seen.add(category)
        difference = spent - limit
        expected_status = ("exceeded" if difference >= 0.01 else
                           "limitReached" if abs(difference) < 0.01 else
                           "nearLimit" if spent / limit >= 0.8 else "onTrack")
        if status != expected_status:
            _fail("Budget status does not match its amounts.")
        clean.append({"category": category, "limit": limit,
                      "spent": spent, "remaining_budget": remaining, "status": status})
    return {"state": state, "items": clean}


def _goal_section(value):
    if not isinstance(value, dict):
        _fail("savings_goals must be an object.")
    _keys(value, {"state", "items"})
    state, items = value.get("state"), value.get("items")
    if not isinstance(state, str) or state not in _GOAL_STATES:
        _fail("Invalid savings_goals state.")
    if not isinstance(items, list) or len(items) > 50:
        _fail("Invalid savings goal items.")
    if state in {"available", "partial"} and not items or state in {"noRecords", "unavailable"} and items:
        _fail("Savings goal items do not match the section state.")
    clean, has_unavailable = [], False
    for item in items:
        if not isinstance(item, dict):
            _fail("Savings goal item must be an object.")
        _keys(item, {"state", "target", "saved", "remaining", "progress", "goal_status"})
        item_state = item.get("state")
        if not isinstance(item_state, str) or item_state not in {"available", "unavailable"}:
            _fail("Invalid goal item state.")
        target = item.get("target")
        if target is not None:
            target = _number(target, "goal target")
            if target <= 0:
                _fail("Goal target must be positive.")
        if item_state == "unavailable":
            has_unavailable = True
            if any(item.get(key) is not None for key in ("saved", "remaining", "progress", "goal_status")):
                _fail("Unavailable goal progress fields must be null.")
            clean.append({"state": item_state, "target": target, "saved": None, "remaining": None,
                          "progress": None, "goal_status": None})
            continue
        if target is None:
            _fail("Available goal requires a target.")
        saved = _number(item.get("saved"), "goal saved amount")
        remaining = _number(item.get("remaining"), "goal remaining amount")
        progress = _number(item.get("progress"), "goal progress")
        status = item.get("goal_status")
        if progress > 1 or not isinstance(status, str) or status not in {"active", "completed", "overdue"}:
            _fail("Invalid goal progress or status.")
        if abs(remaining - max(target - saved, 0)) > 0.02 or abs(progress - min(saved / target, 1)) > 0.0001:
            _fail("Goal progress does not match its amounts.")
        clean.append({"state": item_state, "target": target, "saved": saved,
                      "remaining": remaining, "progress": progress, "goal_status": status})
    if state == "available" and has_unavailable or state == "partial" and not has_unavailable:
        _fail("Savings goal state does not match item availability.")
    return {"state": state, "items": clean}


def _number(value, name, *, signed=False):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        _fail(f"{name} must be a number.")
    number = float(value)
    if not math.isfinite(number) or abs(number) > _AMOUNT_LIMIT or (not signed and number < 0):
        _fail(f"{name} is outside the allowed range.")
    return number


def _label(value):
    if not isinstance(value, str) or not value.strip() or len(value) > 80:
        _fail("Category must be short text.")
    return value.strip()


def _category(value):
    label = _label(value)
    if label not in _CATEGORIES:
        _fail("Unknown financial category.")
    return label


def _keys(value, allowed):
    if set(value) - allowed:
        _fail("Summary contains unsupported fields.")


def _fail(message):
    raise SummaryValidationError(message)
