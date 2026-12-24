"""Deterministic financial facts from authenticated, read-only repository data."""
from datetime import datetime
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
import re

from financial_data_repository import FINANCE_TZ, FinancialDataError
from financial_tool_selection import CATEGORIES, category_name, validate_selection

_ZERO = Decimal("0")
_CENT = Decimal("0.01")
_MAX = Decimal("1000000000000")


def _money(value, *, positive=False):
    if isinstance(value, bool) or not isinstance(value, (int, float, Decimal)):
        raise FinancialDataError()
    try:
        amount = Decimal(str(value))
        if not amount.is_finite() or amount < 0 or amount > _MAX or (positive and amount == 0):
            raise FinancialDataError()
        if amount != amount.quantize(_CENT):
            raise FinancialDataError()
        return amount
    except InvalidOperation:
        raise FinancialDataError() from None


def _number(value):
    if not value.is_finite() or abs(value) > _MAX:
        raise FinancialDataError()
    return float(value.quantize(_CENT, rounding=ROUND_HALF_UP))


def normalize_category(value):
    # Match Flutter's ExpenseCategories.normalize for stored records.
    if isinstance(value, str):
        return next((c for c in CATEGORIES if c.lower() == value.strip().lower()), "Uncategorized")
    return "Uncategorized"


class FinancialTools:
    def __init__(self, repository, now=None):
        self.repo = repository
        self.now = now or (lambda: datetime.now(FINANCE_TZ))

    def current_period(self):
        return self.now().astimezone(FINANCE_TZ).strftime("%Y-%m")

    def period(self, value):
        now = self.now().astimezone(FINANCE_TZ)
        current = now.year * 12 + now.month - 1
        if value == "current_month":
            index = current
        elif value == "previous_month":
            index = current - 1
        elif isinstance(value, str) and re.fullmatch(r"\d{4}-(?:0[1-9]|1[0-2])", value):
            year, month = map(int, value.split("-"))
            index = year * 12 + month - 1
        else:
            raise ValueError("Invalid period")
        if not 0 <= current - index <= 12:
            raise ValueError("Unsupported period")
        return f"{index // 12:04d}-{index % 12 + 1:02d}"

    def _transactions(self, uid, period):
        rows = self.repo.transactions(uid, period)
        income, expenses, categories = _ZERO, _ZERO, {}
        for row in rows:
            if not isinstance(row, dict) or row.get("type") not in ("income", "expense"):
                raise FinancialDataError()
            amount = _money(row.get("amount"), positive=True)
            if row["type"] == "income":
                income += amount
            else:
                expenses += amount
                cat = normalize_category(row.get("category"))
                categories[cat] = categories.get(cat, _ZERO) + amount
        return bool(rows), income, expenses, categories

    def execute(self, uid, name, arguments):
        name, args = validate_selection(name, arguments, self.period)
        period = args.get("period", self.current_period())
        if name == "get_savings_progress" and period != self.current_period():
            raise ValueError("Historical savings snapshots are unavailable")
        facts = []

        def fact(metric, amount=None, *, category=None, status="available", values=None, at=None):
            facts.append({"id": f"F{len(facts) + 1}", "operation": name, "metric": metric,
                          "category": category, "period": at or period,
                          "amount": None if amount is None else _number(amount),
                          "currency": "PKR", "values": values or {}, "status": status,
                          "provenance": {"source": "authenticated_firestore",
                                         "calculation": "financeai_v1"}})

        if name == "get_savings_progress":
            goals = self.repo.savings(uid)
            if not goals:
                fact("savings_saved", status="no_records")
            else:
                target = saved = remaining = _ZERO
                for goal, contributions in goals:
                    if not isinstance(goal.get("targetDate"), datetime):
                        raise FinancialDataError()
                    t = _money(goal.get("targetAmount"), positive=True)
                    initial = _money(goal.get("initialSavedAmount"))
                    contributed = _ZERO
                    for item in contributions:
                        if not isinstance(item, dict) or not isinstance(item.get("contributedAt"), datetime):
                            raise FinancialDataError()
                        contributed += _money(item.get("amount"), positive=True)
                    s = initial + contributed
                    target += t
                    saved += s
                    remaining += max(_ZERO, t - s)
                fact("savings_saved", saved, values={"target": _number(target),
                    "remaining": _number(remaining), "goal_count": len(goals)})
            return facts

        if name == "get_budget_status":
            budgets = self.repo.budgets(uid, period)
            if not budgets:
                fact("budget_spent", category=args["category"], status="no_records")
                return facts
            _, _, _, categories = self._transactions(uid, period)
            wanted = args["category"]
            seen = set()
            for row in budgets:
                cat = row.get("category")
                if cat not in CATEGORIES or cat in seen:
                    raise FinancialDataError()
                seen.add(cat)
                limit = _money(row.get("limit"), positive=True)
                if wanted is not None and cat != wanted:
                    continue
                spent = categories.get(cat, _ZERO) if cat != "Uncategorized" else _ZERO
                remaining = limit - spent
                fact("budget_spent", spent, category=cat, values={
                    "limit": _number(limit), "remaining": _number(remaining),
                    "overspent": _number(max(_ZERO, -remaining))})
            if not facts:
                fact("budget_spent", category=wanted, status="no_records")
            return facts

        exists, income, expenses, categories = self._transactions(uid, period)
        if name == "compare_spending":
            cat, other_period, other_cat = args["category"], args["comparison_period"], args["comparison_category"]
            if other_period is not None:
                other_exists, _, other_total, other_categories = self._transactions(uid, other_period)
                other_cat = cat
            else:
                other_period, other_exists, other_total, other_categories = period, exists, expenses, categories
            if not exists or not other_exists:
                fact("spending_comparison", category=cat, status="no_records")
            else:
                a = categories.get(cat, _ZERO) if cat else expenses
                b = other_categories.get(other_cat, _ZERO) if other_cat else other_total
                fact("spending_comparison", a, category=cat, values={
                    "comparison_period": other_period, "comparison_category": other_cat,
                    "comparison_amount": _number(b), "difference": _number(a - b)})
        elif not exists:
            fact({"get_spending_summary": "spending_total", "get_category_spending": "category_spending",
                  "get_income_summary": "income"}[name], category=args.get("category"), status="no_records")
        elif name == "get_category_spending":
            cat = args["category"]
            fact("category_spending", categories.get(cat, _ZERO), category=cat)
        elif name == "get_income_summary":
            fact("income", income)
            fact("expenses", expenses)
            fact("net_cash_flow", income - expenses)
        elif name == "get_spending_summary":
            fact("spending_total", expenses)
            for cat, amount in sorted(categories.items(), key=lambda item: (-item[1], item[0])):
                fact("category_spending", amount, category=cat)
            if categories:
                highest = max(categories.values())
                for cat in sorted(c for c, amount in categories.items() if amount == highest):
                    fact("highest_spending", highest, category=cat)
            else:
                fact("highest_spending", status="no_records")
        return facts


def render_facts(facts):
    """Render trusted facts without accepting model-written financial claims."""
    def money(amount):
        return f"PKR {amount:,.2f}"

    lines = []
    for f in facts:
        if f["status"] in {"partial", "unavailable"}:
            lines.append(f"The data for {f['period']} is incomplete or unavailable.")
            continue
        if f["status"] != "available":
            if f["metric"] == "highest_spending":
                lines.append(f"No expense categories were recorded for {f['period']}.")
            elif f["metric"] == "budget_spent":
                category = f"{f['category']} " if f["category"] else ""
                lines.append(f"No {category}budget was recorded for {f['period']}.")
            elif f["metric"] == "category_spending":
                lines.append(f"No transaction records were found for {f['period']}.")
            elif f["metric"] == "savings_saved":
                lines.append("No savings goals were recorded.")
            elif f["metric"] == "spending_comparison":
                lines.append("There are too few spending records to make that comparison.")
            else:
                lines.append(f"No {f['operation'].replace('_', ' ')} records were found for {f['period']}.")
            continue
        metric, amount, values = f["metric"], f["amount"], f["values"]
        category, period = f["category"], f["period"]
        if metric == "budget_spent":
            lines.append(f"{category} budget in {period}: spent {money(amount)} of {money(values['limit'])}, "
                         f"{'over by ' + money(values['overspent']) if values['overspent'] else 'remaining ' + money(values['remaining'])}.")
        elif metric == "spending_comparison":
            other_category = values["comparison_category"]
            first = f"{category} spending" if category else "Overall spending"
            second = f"{other_category} spending" if other_category else "overall spending"
            diff = values["difference"]
            relation = ("Both amounts were equal." if diff == 0 else
                        f"The first was {money(abs(diff))} {'higher' if diff > 0 else 'lower'}.")
            lines.append(f"{first} was {money(amount)} in {period}; {second} was "
                         f"{money(values['comparison_amount'])} in {values['comparison_period']}. {relation}")
        elif metric == "savings_saved":
            lines.append(f"Across your goals, {money(amount)} is saved toward {money(values['target'])}, "
                         f"with {money(values['remaining'])} remaining.")
        elif metric == "highest_spending":
            lines.append(f"{category} was among your highest-spending categories in {period}, "
                         f"at {money(amount)}.")
        else:
            label = f"{category} spending" if category else metric.replace("_", " ").capitalize()
            lines.append(f"{label} in {period}: {money(amount)}.")
    return " ".join(lines)
