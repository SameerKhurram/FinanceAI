# FinanceAI architecture

## Components

- **Flutter mobile app** provides authentication screens, transaction and budget workflows, savings goals, monthly history, charts, prediction results, and the chatbot interface.
- **Firebase Authentication** signs users in with email and password or Google sign-in. The app obtains Firebase ID tokens for authenticated backend requests.
- **Cloud Firestore** stores user-scoped profiles, transactions, budgets, goals, contributions, and notification data. Firestore rules check that a signed-in UID owns the corresponding `/users/{userId}` data.
- **Flask API** verifies Firebase ID tokens for protected endpoints and provides expense categorization, next-month prediction, and chat routes. `/health` returns a basic service health response.
- **Expense categorization model** uses a scikit-learn TF-IDF vectorizer and Logistic Regression classifier loaded from trained artifacts. The artifacts and original financial datasets are excluded from the public repository pending provenance and redistribution review. Low-confidence suggestions fall back to `Other` for review.
- **Spending prediction** fits scikit-learn Linear Regression to completed monthly totals, using three preceding month totals and the target calendar month as features. The API validates the history and returns an estimate.
- **AI chat** uses Groq's chat completions API. Chat intent and tool selection are constrained by backend validation. Financial tools read authorized user data through the Firestore repository, while response logic constrains personal financial claims.

## Main data flows

```mermaid
flowchart LR
    User --> App[Flutter Android app]
    App --> Auth[Firebase Authentication]
    App --> DB[(Cloud Firestore)]
    App -->|Firebase ID token and request| API[Flask API]
    API -->|verify ID token| Auth
    API -->|authorized financial tools| DB
    API --> Cat[TF-IDF and Logistic Regression]
    API --> Pred[Linear Regression]
    API -->|chat intent, selection, and response| Groq[Groq API]
```

CSV files are parsed by the Flutter app before the user reviews and saves transactions. Android SMS import reads the device inbox only after the app checks Android support and receives SMS permission. Parsed transactions are presented for review. The Flutter backup service encrypts exported backup content with AES-GCM and derives its encryption key with PBKDF2.

## Production deployment structure

The separate production backend deployment package contains Python source, its deployed categorization artifacts, `.python-version`, runtime requirements, and `render_prod_wsgi.py`. The public application source repository excludes the two local model artifacts and original training datasets. A new backend deployment must provide compatible artifacts from an authorized training workflow. The production WSGI entry point validates the production Firebase project and service-account credential file before it imports the Flask app. Render service settings and secret values are configured outside the public source repository.

The Android production flavor uses the production Firebase client configuration. The app's backend base URL is supplied at build time through `FINANCEAI_BACKEND_BASE_URL` or the client defaults. HTTP is accepted only for debug builds on private development hosts. Non-debug builds require HTTPS.
