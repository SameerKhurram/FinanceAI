"""Compose natural guidance around locally rendered, verified financial facts.

Free-form factual prose is deliberately excluded. The model controls the order
of facts and writes guidance within a small, compositional language.
"""
import logging
import math
import re

from chat_service import ChatError
from chat_diagnostics import failure
from conversation_safety import contains_literal_money, unsupported_personal_claim
from financial_tool_selection import CATEGORIES
from financial_tools import render_facts

logger = logging.getLogger(__name__)
_OPERATIONS = {"get_spending_summary", "get_category_spending", "compare_spending",
               "get_budget_status", "get_savings_progress", "get_income_summary"}
_METRICS = {"spending_total", "category_spending", "highest_spending", "spending_comparison",
            "budget_spent", "savings_saved", "income", "expenses", "net_cash_flow"}
_OP_METRICS = {
    "get_spending_summary": {"spending_total", "category_spending", "highest_spending"},
    "get_category_spending": {"category_spending"},
    "compare_spending": {"spending_comparison"},
    "get_budget_status": {"budget_spent"},
    "get_savings_progress": {"savings_saved"},
    "get_income_summary": {"income", "expenses", "net_cash_flow"},
}
_MONTH = re.compile(r"\d{4}-(?:0[1-9]|1[0-2])")


def fact_forms(fact):
    """Permitted claim forms. Slots are filled exclusively from the fact."""
    metric = fact["metric"]
    if metric == "category_spending":
        return ["You spent {amount} on {category} in {period}.",
                "Your {category} spending was {amount} in {period}.",
                "In {period}, {category} accounted for {amount} of your spending."]
    if metric == "spending_total":
        return ["You spent {amount} in {period}.",
                "Your total spending in {period} was {amount}."]
    if metric == "highest_spending":
        return ["In {period}, {category} was among your highest-spending categories at {amount}.",
                "{category} was among your top spending categories in {period}, at {amount}."]
    if metric == "income":
        return ["Your recorded income in {period} was {amount}.",
                "You received {amount} in recorded income in {period}."]
    if metric == "expenses":
        return ["Your expenses in {period} were {amount}.",
                "You spent {amount} in {period}."]
    if metric == "net_cash_flow":
        return ["Your net cash flow in {period} was {amount}.",
                "In {period}, your income minus expenses was {amount}."]
    if metric == "budget_spent":
        if fact["values"]["overspent"] > 0:
            return ["You spent {amount} of your {category} budget of {limit} in {period}, "
                    "going over by {overspent}.",
                    "Your {category} budget was exceeded by {overspent} in {period}: "
                    "{amount} spent against a limit of {limit}."]
        return ["In {period}, you spent {amount} of your {category} budget of {limit}, "
                "leaving {remaining}.",
                "Your {category} budget had {remaining} left in {period}, "
                "with {amount} spent out of {limit}."]
    if metric == "savings_saved":
        return ["As of {period}, across your goals you have saved {amount} toward {target}, "
                "with {remaining} remaining.",
                "As of {period}, your goals show {amount} saved against a combined target of {target}. "
                "{remaining} remains."]
    if metric == "spending_comparison":
        values = fact["values"]
        difference = values["difference"]
        if values["comparison_period"] != fact["period"]:
            if difference == 0:
                return ["{first_label} was {amount} in {period}, matching "
                        "{comparison_amount} in {comparison_period}."]
            return ["{first_label} was {amount} in {period}, compared with "
                    "{comparison_amount} in {comparison_period}. "
                    "The first amount was {difference} {relation}."]
        if difference == 0:
            return ["In {period}, {first_label} and {second_label} were both {amount}."]
        return ["In {period}, {first_label} was {amount}, while {second_label} was {comparison_amount}. "
                "The first amount was {difference} {relation}.",
                "{first_label} came to {amount} in {period}, versus {comparison_amount} "
                "for {second_label}. The first amount was {difference} {relation}."]
    return []


def render_form(fact, form):
    if form not in fact_forms(fact):
        raise ValueError()
    def money(value):
        return f"PKR {value:,.2f}"
    values = fact["values"]
    slots = {"amount": money(fact["amount"]), "period": fact["period"],
             "category": fact["category"]}
    for key in ("limit", "remaining", "overspent", "target"):
        if key in values:
            slots[key] = money(values[key])
    if fact["metric"] == "spending_comparison":
        difference = values["difference"]
        slots.update(first_label=f"{fact['category']} spending" if fact["category"] else "Overall spending",
                     second_label=f"{values['comparison_category']} spending"
                     if values["comparison_category"] else "overall spending",
                     comparison_amount=money(values["comparison_amount"]),
                     comparison_period=values["comparison_period"],
                     difference=money(abs(difference)),
                     relation="higher" if difference > 0 else "lower")
    return form.format_map(slots)


def _number(value, signed=False):
    return (type(value) in (int, float) and math.isfinite(value)
            and abs(value) <= 1_000_000_000_000 and (signed or value >= 0))


def fact_context(facts):
    if not isinstance(facts, list) or not 1 <= len(facts) <= 25:
        raise ValueError()
    context, seen = [], set()
    scope = None
    for fact in facts:
        if (not isinstance(fact, dict) or set(fact) != {
                "id", "operation", "metric", "category", "period", "amount",
                "currency", "values", "status", "provenance"}):
            raise ValueError()
        ref, op, metric = fact["id"], fact["operation"], fact["metric"]
        category, period, status = fact["category"], fact["period"], fact["status"]
        if (not isinstance(ref, str) or not re.fullmatch(r"F[1-9]\d?", ref) or ref in seen
                or op not in _OPERATIONS or metric not in _OP_METRICS[op]
                or category is not None and category not in CATEGORIES
                or metric in {"category_spending", "highest_spending", "budget_spent"}
                and status == "available" and category is None
                or metric in {"spending_total", "savings_saved", "income", "expenses", "net_cash_flow"}
                and category is not None
                or not isinstance(period, str) or not _MONTH.fullmatch(period)
                or fact["currency"] != "PKR" or not isinstance(fact["values"], dict)
                or fact["provenance"] != {"source": "authenticated_firestore", "calculation": "financeai_v1"}
                or status not in {"available", "no_records", "partial", "unavailable"}):
            raise ValueError()
        seen.add(ref)
        if scope is None:
            scope = (op, period)
        elif scope != (op, period):
            raise ValueError()
        amount, values = fact["amount"], fact["values"]
        item = {"id": ref, "operation": op, "metric": metric, "category": category,
                "period": period, "status": status}
        if status != "available":
            if amount is not None or values:
                raise ValueError()
        else:
            if not _number(amount, signed=metric == "net_cash_flow"):
                raise ValueError()
            if metric in {"spending_total", "category_spending", "highest_spending",
                          "spending_comparison", "budget_spent", "expenses"}:
                item["has_spending"] = amount > 0
            if metric == "budget_spent":
                if (set(values) != {"limit", "remaining", "overspent"}
                        or not _number(values["limit"]) or values["limit"] <= 0
                        or not _number(values["remaining"], signed=True)
                        or not _number(values["overspent"])
                        or abs(values["limit"] - amount - values["remaining"]) > .021
                        or abs(max(0, -values["remaining"]) - values["overspent"]) > .021):
                    raise ValueError()
                item["budget_status"] = ("over" if values["overspent"] > 0 else
                                         "at_limit" if values["remaining"] == 0 else "under")
            elif metric == "spending_comparison":
                if (set(values) != {"comparison_period", "comparison_category", "comparison_amount", "difference"}
                        or not isinstance(values["comparison_period"], str)
                        or not _MONTH.fullmatch(values["comparison_period"])
                        or values["comparison_category"] is not None and values["comparison_category"] not in CATEGORIES
                        or not _number(values["comparison_amount"])
                        or not _number(values["difference"], signed=True)
                        or abs(amount - values["comparison_amount"] - values["difference"]) > .021):
                    raise ValueError()
                other_category = values["comparison_category"]
                if ((values["comparison_period"] == period and
                     (category is None or other_category is None or category == other_category))
                        or (values["comparison_period"] != period and other_category != category)):
                    raise ValueError()
                item.update(comparison_period=values["comparison_period"],
                            comparison_category=values["comparison_category"],
                            relation="higher" if values["difference"] > 0 else
                                     "lower" if values["difference"] < 0 else "equal")
            elif metric == "savings_saved":
                if (set(values) != {"target", "remaining", "goal_count"}
                        or not _number(values["target"]) or not _number(values["remaining"])
                        or type(values["goal_count"]) is not int or values["goal_count"] <= 0):
                    raise ValueError()
                item["has_remaining"] = values["remaining"] > 0
            elif values:
                raise ValueError()
            item["forms"] = fact_forms(fact)
        context.append(item)
    return context


def _guidance_language(context):
    """Build a grammar of suggestions appropriate to the available facts.

    Only verb/object/purpose combinations are accepted. This prevents factual
    claims, invented causes and forecasts from entering through free text.
    """
    metrics = {f["metric"] for f in context}
    categories = {f["category"] for f in context if f["category"]}
    categories.update(f["comparison_category"] for f in context if f.get("comparison_category"))
    objects = set()
    if metrics & {"spending_total", "category_spending", "highest_spending",
                  "spending_comparison", "budget_spent", "expenses"}:
        objects.update({"spending", "your expenses"})
        if any(f.get("has_spending") for f in context):
            objects.add("your recent purchases")
    if categories:
        for category in categories:
            objects.add(f"your {category} spending")
            if any(f["category"] == category and f.get("has_spending") for f in context):
                objects.add(f"your {category} purchases")
    if "budget_spent" in metrics:
        objects.update({"your budgets", "your budget limits", "your category limits"})
    if "savings_saved" in metrics:
        objects.update({"your savings goals", "your savings progress"})
    if metrics & {"income", "expenses", "net_cash_flow"}:
        objects.update({"your cash flow", "your income and expenses"})
    verbs = {"review": "reviewing", "track": "tracking", "compare": "comparing",
             "check": "checking", "monitor": "monitoring", "revisit": "revisiting"}
    purposes = {"", " to see which costs could wait",
                " to identify costs you could comfortably reduce",
                " to see what you can adjust", " as you plan ahead",
                " before setting your next limit"}
    starts = ("you could ", "you can ", "you might ", "you may want to ",
              "it may help to ", "it could help to ", "a useful next step is to ",
              "consider ", "try ")
    allowed = set()
    for verb, gerund in verbs.items():
        for start in starts:
            form = gerund if start in ("consider ", "try ") else verb
            for obj in objects:
                for purpose in purposes:
                    allowed.add((start + form + " " + obj + purpose + ".").lower())
    return allowed


def render_plan(plan, facts, context, question):
    if not isinstance(plan, dict) or set(plan) != {"parts"}:
        raise ValueError()
    parts = plan["parts"]
    if not isinstance(parts, list) or not 1 <= len(parts) <= 16:
        raise ValueError()
    by_id = {f["id"]: f for f in facts}
    allowed = _guidance_language(context)
    used, output, guidance_count = set(), [], 0
    for part in parts:
        if not isinstance(part, dict) or set(part) != {"kind", "ref", "text"}:
            raise ValueError()
        kind, ref, text = part["kind"], part["ref"], part["text"]
        if kind == "fact":
            if not isinstance(ref, str) or ref not in by_id or ref in used:
                raise ValueError()
            used.add(ref)
            if text is not None and not isinstance(text, str):
                raise ValueError()
            output.append(render_facts([by_id[ref]]) if text is None else render_form(by_id[ref], text))
        elif kind == "guidance":
            if (ref is not None or not isinstance(text, str) or len(text) > 180
                    or text.lower() not in allowed or text.lower() in (s.lower() for s in output)):
                raise ValueError()
            guidance_count += 1
            if guidance_count > 2:
                raise ValueError()
            output.append(text)
        else:
            raise ValueError()
    if not used:
        raise ValueError()
    op = facts[0]["operation"]
    if op == "get_spending_summary":
        if re.search(r"\b(?:most|highest|largest|biggest|top)\b", question, re.I):
            required = {f["id"] for f in facts if f["metric"] == "highest_spending"}
        elif re.search(r"\b(?:breakdown|categories|by category)\b", question, re.I):
            required = {f["id"] for f in facts if f["metric"] != "highest_spending"}
        else:
            required = {facts[0]["id"]}
    else:
        required = set(by_id)
    if not required.issubset(used):
        raise ValueError()
    return " ".join(output)


_REFERENCE = re.compile(r"\{\{(F[1-9]\d?)\.([a-z_]+)\}\}")


def natural_references(facts):
    """Build local-only values and provider-safe metadata for reference rendering."""
    slots, metadata = {}, []
    for fact in facts:
        ref = fact["id"]
        if fact["status"] != "available":
            continue
        values = fact["values"]
        local = {"amount": f"PKR {fact['amount']:,.2f}", "period": fact["period"]}
        if fact["category"]:
            local["category"] = fact["category"]
        for key in ("limit", "remaining", "overspent", "target", "comparison_amount"):
            if key in values:
                local[key] = f"PKR {values[key]:,.2f}"
        if fact["metric"] == "spending_comparison":
            local["comparison_period"] = values["comparison_period"]
            if values["comparison_category"]:
                local["comparison_category"] = values["comparison_category"]
            difference = values["difference"]
            local["difference"] = f"PKR {abs(difference):,.2f}"
            local["relation"] = "higher" if difference > 0 else "lower" if difference < 0 else "equal"
        slots[ref] = local
        metadata.append({"id": ref, "metric": fact["metric"], "category": fact["category"],
                         "period": fact["period"], "references": [
                             "{{" + ref + "." + key + "}}" for key in local],
                         **({"budget_status": "over" if values["overspent"] else
                             "at_limit" if not values["remaining"] else "under"}
                            if fact["metric"] == "budget_spent" else {})})
    return slots, metadata


def render_natural(text, facts, question):
    """Render only known references. Financial values never come from model prose."""
    if not isinstance(text, str) or not text.strip() or len(text) > 3000:
        raise ValueError()
    slots, _ = natural_references(facts)
    references = _REFERENCE.findall(text)
    if not references or any(ref not in slots or key not in slots[ref] for ref, key in references):
        raise ValueError()
    plain = _REFERENCE.sub("", text)
    if (re.search(r"[{}\d]|\b(?:pkr|rupees?|dollars?)\b|[$£€₨]", plain, re.I)
            or contains_literal_money(plain)
            or re.search(r"\b(?:i|we)(?:'ve| have)?\s+(?:checked|updated|saved|transferred|deleted|paid|created|recorded|added)\b", plain, re.I)
            or re.search(r"\b(?:spent|paid|earned|saved|remaining|limit)\s+(?:about\s+)?"
                         r"(?:zero|one|two|three|four|five|six|seven|eight|nine|ten|"
                         r"twenty|thirty|hundred|thousand|million)\b", plain, re.I)):
        raise ValueError()
    for sentence in re.split(r"(?<=[.!?])\s+|\n", text):
        sentence_refs = _REFERENCE.findall(sentence)
        if len({ref for ref, _ in sentence_refs}) > 1:
            raise ValueError()
        if sentence_refs:
            ref = sentence_refs[0][0]
            fact = next(f for f in facts if f["id"] == ref)
            allowed = {fact["category"], fact["values"].get("comparison_category")}
            literal = _REFERENCE.sub("", sentence)
            if any(re.search(r"\b" + re.escape(c) + r"\b", literal, re.I)
                   for c in CATEGORIES if c not in allowed and c != "Other"):
                raise ValueError()
            for match in _REFERENCE.finditer(sentence):
                prefix = sentence[:match.start()]
                if re.search(r"\b(?:spent|saved|earned|received)\s+(?:about\s+)?$", prefix, re.I):
                    if match[2] != "amount":
                        raise ValueError()
                if fact["metric"] == "budget_spent":
                    if (re.search(r"\b(?:limit|budget)\s+(?:of|is|was)\s*$", prefix, re.I)
                            and match[2] != "limit"):
                        raise ValueError()
                    if (re.search(r"\b(?:leaving|remaining)\s*$", prefix, re.I)
                            and match[2] != "remaining"):
                        raise ValueError()
        if not sentence_refs and unsupported_personal_claim(sentence):
            raise ValueError()
        if re.search(r"\b(?:because|due to|caused by)\b", sentence, re.I) and unsupported_personal_claim(sentence):
            raise ValueError()
        if sentence_refs and re.search(
                r"\b(?:higher|lower|increased|decreased|rose|fell|grew|more than|less than|"
                r"over budget|under budget|above|below)\b", sentence, re.I):
            ref = sentence_refs[0][0]
            fact = next(f for f in facts if f["id"] == ref)
            if fact["metric"] == "spending_comparison":
                if (ref, "relation") not in sentence_refs:
                    raise ValueError()
            elif fact["metric"] == "budget_spent":
                if re.search(r"\bover budget\b", sentence, re.I) and not fact["values"]["overspent"]:
                    raise ValueError()
                if re.search(r"\bunder budget\b", sentence, re.I) and fact["values"]["remaining"] <= 0:
                    raise ValueError()
                if not any((ref, key) in sentence_refs for key in ("remaining", "overspent")):
                    raise ValueError()
            else:
                raise ValueError()
    allowed_categories = {f["category"] for f in facts}
    allowed_categories.update(f["values"].get("comparison_category") for f in facts)
    if any(re.search(r"\b" + re.escape(c) + r"\b", plain, re.I)
           for c in CATEGORIES if c not in allowed_categories and c != "Other"):
        raise ValueError()
    used = set(references)
    operation = facts[0]["operation"]
    if operation == "get_spending_summary":
        if re.search(r"\b(?:most|highest|largest|biggest|top)\b", question, re.I):
            required = [f for f in facts if f["metric"] == "highest_spending"]
        elif re.search(r"\b(?:breakdown|categories|by category)\b", question, re.I):
            required = [f for f in facts if f["metric"] != "highest_spending"]
        else:
            required = facts[:1]
    else:
        required = facts
    if any((f["id"], "amount") not in used for f in required):
        raise ValueError()
    for fact in required:
        ref, metric = fact["id"], fact["metric"]
        if metric in {"budget_spent", "savings_saved"}:
            extra = {"limit", "remaining", "overspent"} if metric == "budget_spent" else {"target", "remaining"}
            if metric == "budget_spent":
                extra.remove("remaining" if fact["values"]["overspent"] else "overspent")
            if any((ref, key) not in used for key in extra):
                raise ValueError()
        if metric == "spending_comparison" and any(
                (ref, key) not in used for key in ("comparison_amount", "comparison_period", "relation")):
            raise ValueError()
    return _REFERENCE.sub(lambda m: slots[m[1]][m[2]], text.strip())


class FinancialResponseService:
    def __init__(self, chat):
        self.chat = chat

    def respond(self, question, history, facts):
        return self.respond_with_status(question, history, facts)[0]

    def respond_with_status(self, question, history, facts):
        try:
            context = fact_context(facts)
        except (ValueError, TypeError, KeyError):
            raise ChatError("INVALID_FINANCIAL_FACTS", "Financial data is unavailable.", 503) from None
        def qualify(reply):
            if any(f["status"] != "available" for f in context):
                return reply
            metrics = {f["metric"] for f in context}
            if (re.search(r"^\s*why\b", question, re.I)
                    and "spending_comparison" in metrics):
                reply += " The totals alone don't establish the cause of any change."
            if (re.search(r"^\s*is (?:that|it) (?:bad|high|low|too much)\b", question, re.I)
                    and not metrics & {"budget_spent", "spending_comparison"}):
                reply += " This amount alone doesn't show whether it is high for your budget."
            return reply

        if any(f["status"] != "available" for f in context):
            return qualify(render_facts(facts)), "not_needed"
        try:
            _, metadata = natural_references(facts)
            plan = self.chat.compose_financial(question, history, metadata)
            # Legacy injected composers can still return a structured plan.
            reply = (render_natural(plan, facts, question) if isinstance(plan, str)
                     else render_plan(plan, facts, context, question))
            return reply if isinstance(plan, str) else qualify(reply), "generated"
        except Exception as error:
            code = error.code if isinstance(error, ChatError) else "INVALID_RESPONSE_PLAN"
            failure("financial_response", code)
            return qualify(render_facts(facts)), "fallback"
