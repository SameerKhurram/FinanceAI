# FinanceAI

FinanceAI is a Flutter personal finance application developed as a Final Year Project. It helps users organize income and expenses, review budgets and savings goals, import transactions, and understand spending patterns. A Python Flask backend provides expense category suggestions, spending estimates, and authenticated AI chat services.

## FYP purpose

The project addresses the difficulty of keeping transaction records, budgets, and savings goals together and turning them into useful spending summaries. It explores how a mobile finance manager can combine transaction tracking, Firebase-backed user data, lightweight machine learning, and a conversational financial assistant. It was built and evaluated as an academic software engineering project.

## Features

- Track income and expenses, review transaction history, and import bank statement CSV files.
- On Android, request SMS permission and parse supported bank transaction messages for review and import.
- Create budgets and savings goals, record goal contributions, and view budget and goal reminders.
- Review monthly history and spending charts.
- Request expense category suggestions from a TF-IDF and Logistic Regression model hosted by the Flask API.
- Estimate next-month spending from completed monthly totals using a lag-based Linear Regression model.
- Ask the AI chatbot general financial questions and supported questions about the user's financial summaries.
- Export and restore encrypted finance backups.
- Review investment education and rule-based suggestions based on the user's selected risk preference.

## Technology

- Flutter and Dart for the mobile client.
- Firebase Authentication for email and Google sign-in.
- Cloud Firestore for user profiles, transactions, budgets, goals, contributions, and notifications.
- Python and Flask for authenticated APIs.
- scikit-learn and Joblib for backend model inference.
- Groq's chat completions API for the chatbot and related intent and response tasks. The default model identifier is `openai/gpt-oss-120b` and can be overridden with `GROQ_CHAT_MODEL`.

The original financial datasets are not publicly distributed because their source, licensing, and privacy status have not been verified. The trained categorization artifacts are also excluded until data provenance and redistribution rights are verified. The hosted production backend and its deployment artifacts are maintained separately from this public source repository.

## AI model overview

- **Expense categorization** applies a TF-IDF vectorizer and Logistic Regression classifier to expense descriptions. The six supported model categories are Food, Travel, Shopping, Bills, Health, and Entertainment. Low-confidence predictions fall back to `Other` for user review. A backend deployment must provide compatible trained artifacts at the paths documented in [docs/setup.md](docs/setup.md).
- **Spending prediction** fits Linear Regression to validated completed monthly totals. Its features use the preceding three consecutive months and the target calendar month. The backend requires at least 18 completed months and sufficient training examples.
- **AI chatbot** calls Groq for general financial assistance, intent interpretation, tool selection, and response phrasing. Backend validation and financial tools constrain supported personal finance operations.

## Architecture

The Flutter app handles the user interface, account sign-in, and Firebase-scoped financial data operations. It sends authenticated HTTP requests to Flask for expense categorization, spending prediction, and AI chat. The backend verifies Firebase ID tokens, loads the saved categorization model and vectorizer, and calls Groq for chatbot tasks. Financial summaries and facts are validated and constrained by backend and client logic.

See [docs/architecture.md](docs/architecture.md) for component responsibilities and data flow.

## Requirements

- Flutter SDK 3.44 or later and a compatible Dart SDK.
- Python 3.14.5 for the backend environment described by `.python-version`.
- Android Studio and Android SDK for Android development.
- A Firebase project configured for the app. The Android Firebase client configuration is located at `android/app/google-services.json`.
- Groq API access for chatbot features.

## Setup

The source repository does not include the trained categorization artifacts. A new backend deployment is not immediately runnable until compatible, authorized artifacts are supplied. The hosted production backend is separate from this repository and is not changed by these setup steps.

1. Install Flutter and the Android SDK, then run `flutter pub get` from the repository root.
2. Create a Python virtual environment and install backend requirements.

   ```powershell
   py -3.14 -m venv backend/.venv
   backend\.venv\Scripts\Activate.ps1
   python -m pip install -r backend/requirements.txt
   ```

3. Configure the Android app with the Firebase project's `google-services.json`. The supplied file is public client configuration. For a different Firebase project, replace it with that project's Android configuration and set up Firebase Authentication and Firestore rules for the app.
4. Provide compatible categorization artifacts using the exact filenames and locations documented in [docs/setup.md](docs/setup.md). Obtain them from a training workflow whose data use and redistribution are authorized. The repository does not include the original training datasets or a dedicated categorization-model training script.
5. Configure backend credentials locally through environment variables or Google Application Default Credentials. Never commit a Groq key or Firebase Admin service-account file. See [docs/setup.md](docs/setup.md).
6. Start Flask from the project root with `python backend/app.py`.
7. In a second terminal, start the app. For an Android emulator, point the app at the host backend using `--dart-define=FINANCEAI_BACKEND_BASE_URL=http://10.0.2.2:5000`.

## Tests

Run Flutter tests from the project root.

```powershell
flutter test
```

Run Flask backend tests from the project root.

```powershell
python -m pytest backend/tests
```

Backend startup and tests that load the real categorization model require the compatible artifacts described above. Other tests use test doubles where applicable.

Firestore rules tests use the Firebase Emulator Suite. From `firestore_rules_tests`, install the Node dependencies and run `npm test`. A Firebase CLI installation is required for the emulator command.

## Screenshots

The `screenshots/` directory lists the app screens intended for project documentation. Add screenshots only after checking that they contain no real personal financial records, account identifiers, or credentials.

## Deployment

The Flask source includes a production WSGI entry point and Render dependency file. The hosted production backend and its model artifacts are separate from this public source repository. Render dashboard settings and secrets must be configured separately. The Flutter production Android flavor uses the production Firebase client configuration. See [docs/deployment.md](docs/deployment.md) before deploying or distributing a build.

## Future improvements

- Add a documented release-signing and APK distribution process.
- Add Firebase App Check and review abuse controls for public access.
- Add deployment health and service monitoring.
- Expand platform verification and provide a web build only after Android-specific integrations have suitable web behavior.
- Publish reviewed model evaluation methodology and dataset provenance.

## Academic context

FinanceAI was developed as a Bachelor of Science in Software Engineering Final Year Project. The repository documentation describes the implementation and setup. Evaluation results should be reported from the project's reviewed test and model-evaluation evidence.
