"""Read-only, UID-scoped Firestore access for financial tools."""
import os
import re
import time
from datetime import datetime, timedelta, timezone

MAX_TRANSACTIONS = 5000
MAX_BUDGETS = 200
MAX_GOALS = 100
MAX_CONTRIBUTIONS = 5000
FINANCE_TZ = timezone(timedelta(hours=5))


class FinancialDataError(Exception):
    """Data could not be read completely and safely."""


def valid_uid(uid):
    return isinstance(uid, str) and 0 < len(uid) <= 128 and "/" not in uid and uid not in (".", "..")


def month_bounds(period):
    year, month = map(int, period.split("-"))
    start = datetime(year, month, 1, tzinfo=FINANCE_TZ)
    end = datetime(year + (month == 12), month % 12 + 1, 1, tzinfo=FINANCE_TZ)
    return start, end


class FirestoreFinancialRepository:
    def _user(self, uid):
        if not valid_uid(uid):
            raise FinancialDataError()
        project = os.getenv("FIREBASE_PROJECT_ID", "").strip()
        if not project:
            raise FinancialDataError()
        try:
            import firebase_admin
            from firebase_admin import firestore
            app = firebase_admin.get_app()
            if app.project_id != project:
                raise FinancialDataError()
            return firestore.client(app=app).collection("users").document(uid)
        except Exception:
            raise FinancialDataError() from None

    @staticmethod
    def _read(query, fields, limit, deadline=None):
        try:
            timeout = 10 if deadline is None else min(10, deadline - time.monotonic())
            if timeout <= 0:
                raise FinancialDataError()
            docs = list(query.select(fields).limit(limit + 1).stream(retry=None, timeout=timeout))
            if len(docs) > limit:
                raise FinancialDataError()
            return [(doc.id, doc.to_dict()) for doc in docs]
        except Exception:
            raise FinancialDataError() from None

    def transactions(self, uid, period):
        try:
            from google.cloud.firestore_v1.base_query import FieldFilter
            start, end = month_bounds(period)
            query = (self._user(uid).collection("transactions")
                     .where(filter=FieldFilter("date", ">=", start))
                     .where(filter=FieldFilter("date", "<", end)))
            return [data for _, data in self._read(
                query, ["date", "type", "amount", "category"], MAX_TRANSACTIONS)]
        except Exception:
            raise FinancialDataError() from None

    def budgets(self, uid, period):
        try:
            from google.cloud.firestore_v1.base_query import FieldFilter
            year, month = map(int, period.split("-"))
            query = (self._user(uid).collection("budgets")
                     .where(filter=FieldFilter("year", "==", year))
                     .where(filter=FieldFilter("month", "==", month)))
            return [data for _, data in self._read(
                query, ["category", "limit", "year", "month"], MAX_BUDGETS)]
        except Exception:
            raise FinancialDataError() from None

    def savings(self, uid):
        try:
            deadline = time.monotonic() + 15
            user = self._user(uid)
            goals = self._read(user.collection("goals"),
                               ["targetAmount", "initialSavedAmount", "targetDate"], MAX_GOALS, deadline)
            result, count = [], 0
            for goal_id, goal in goals:
                if not re.fullmatch(r"[^/]+", goal_id):
                    raise FinancialDataError()
                contributions = self._read(
                    user.collection("goals").document(goal_id).collection("contributions"),
                    ["amount", "contributedAt"], MAX_CONTRIBUTIONS - count, deadline)
                count += len(contributions)
                result.append((goal, [data for _, data in contributions]))
            return result
        except Exception:
            raise FinancialDataError() from None
