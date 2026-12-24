# FinanceAI Flask backend

## Local setup

Install backend requirements in your Python environment:

```powershell
python -m pip install -r backend/requirements.txt
```

Configure these environment variables in the shell used to start Flask:

- `GROQ_API_KEY` — required secret used only by the backend.
- `GROQ_CHAT_MODEL` — optional; defaults to `openai/gpt-oss-120b`.
- `GROQ_CHAT_TIMEOUT_SECONDS` — optional; defaults to 20 seconds and is bounded to 1–30 seconds.
- `FIREBASE_PROJECT_ID` — optional when already supplied by Application Default Credentials.
- `GOOGLE_APPLICATION_CREDENTIALS` — optional path to a private Firebase service-account JSON file when not using ADC.

Keep secrets and credential files out of source control. Firebase Admin authentication fails closed if its credentials cannot be initialized. Start the local backend with:

```powershell
python backend/app.py
```

Run backend tests from the repository root:

```powershell
python -m pytest backend/tests
```

## Chat endpoint

`POST /api/v1/chat` requires a verified Firebase ID token and a JSON object with a `message` string. An optional `summary` contains client-calculated aggregate financial data. Unknown request fields, including caller-supplied UIDs, raw transactions, SMS text, and conversation history, are rejected.

Headers:

```text
Authorization: Bearer <Firebase ID token>
Content-Type: application/json
```

General question without personal financial context:

```json
{"message":"What is an emergency fund?"}
```

Personalized question with an optional summary:

```json
{
  "message":"How much did I spend this month?",
  "summary": {
    "currency":"PKR",
    "period":"2026-11",
    "cash_flow": {
      "state":"available",
      "income":100000,
      "expenses":25000,
      "surplus":75000
    }
  }
}
```

The summary must use `PKR` and a `YYYY-MM` period. Supported optional sections are:

- `cash_flow`: state (`available`, `noRecords`, or `unavailable`) and `income`, `expenses`, and `surplus` amounts.
- `expenses_by_category`: state and category/amount items. Categories must be one of Food, Travel, Shopping, Bills, Health, Education, Entertainment, Transfer, Other, or Uncategorized.
- `budgets`: state and category items containing `limit`, `spent`, signed `remaining_budget`, and a validated status (`onTrack`, `nearLimit`, `limitReached`, or `exceeded`).
- `savings_goals`: state (`available`, `partial`, `noRecords`, or `unavailable`) and goal progress items containing `target`, `saved`, `remaining`, `progress`, and `goal_status`. An individual goal item may be marked unavailable with its unavailable progress fields set to null.

The backend validates allowed fields, states, numeric bounds, and consistency between amounts. This validates the summary's shape and arithmetic; Flask does not independently read Firestore or verify that the submitted amounts came from the authenticated user's records. The Flutter app calculates summaries using that user's Firebase-scoped services. Do not send raw records, merchant names, descriptions, or SMS content.

When no summary is supplied, Groq handles general financial education and has no access to Firebase or the user's personal records. When a summary is supplied, exact supported personal totals are answered deterministically from its validated aggregates; Groq may answer general advice questions but cannot supply personal figures.

Successful responses have this form:

```json
{"reply":"Your FinanceAI answer."}
```

Errors have this form:

```json
{"status":"error","code":"UNAUTHENTICATED","message":"A valid Firebase bearer token is required."}
```

Typical error statuses include 400 for malformed requests or invalid summaries, 401 for missing or invalid Firebase tokens, 413 for oversized chat requests, 429 for rate limits/provider limits, 502 for provider or invalid service responses, 503 for unavailable authentication/configuration, and 504 for provider timeouts. The in-memory rate limiter allows 10 requests per verified UID per 60 seconds in a single backend process; it resets on restart and is not distributed across workers.

For local Android emulator testing, the host backend is reachable at `http://10.0.2.2:5000`. The debug Android manifest permits cleartext HTTP for this local setup; keep release networking on HTTPS. This development backend depends on the local machine and internet access to Groq. Production deployment needs HTTPS, managed secret storage, and a distributed rate limiter.

### Physical Android device on a private Wi-Fi network

The Flask server binds to `127.0.0.1` by default. To expose it only on the computer's specific private Wi-Fi address, find that address with `ipconfig`, then in PowerShell set `FINANCEAI_DEV_BIND_HOST` to that private IPv4 address and run `python backend/app.py`. The server rejects wildcard and public bind addresses and keeps Flask debug mode off. Keep the phone and computer on a trusted private network, and do not create a public firewall/router port-forward.

For the development Firebase project, set `FIREBASE_PROJECT_ID` and use locally configured Application Default Credentials for that project; do not put service-account credentials in Flutter or source control. Start the debug app with `--dart-define=FINANCEAI_BACKEND_BASE_URL=http://<computer-private-ip>:5000`. HTTP is accepted only by debug builds and only for loopback/private-network hosts; non-debug builds require HTTPS. The same base URL is used by categorization, spending prediction, and chatbot clients unless an endpoint-specific override is supplied.
