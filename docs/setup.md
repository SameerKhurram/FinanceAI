# FinanceAI development setup

## Prerequisites

- Flutter SDK 3.44 or later with a compatible Dart SDK.
- Python 3.14.5 for the backend environment in `.python-version`.
- Android Studio and Android SDK for Android builds and emulators.
- Node.js, npm, and Firebase CLI if running Firestore rules emulator tests.
- A Firebase project and a Groq API key for live authenticated and chatbot features.

## Flutter application

From the project root, install Flutter packages.

```powershell
flutter pub get
```

The Android client configuration file is `android/app/google-services.json`. It is Firebase client configuration and is not a Firebase Admin service-account credential. For a different project, use its Android client configuration, check the Android package registration, enable the required Authentication providers, and configure Firestore rules for that project.

## Flask backend

The original financial datasets and the trained categorization artifacts are not included in this repository. Dataset provenance, privacy, and redistribution rights have not been verified. A new backend deployment must obtain or train compatible artifacts through an authorized workflow before starting Flask. The backend expects these exact paths:

```text
backend/ml_models/expense_categorization_model.joblib
backend/ml_models/expense_categorization_vectorizer.joblib
```

The inference implementation is in `backend/categorization_service.py`. This repository does not include a dedicated training script for these categorization artifacts. The running production backend and its deployed artifacts are maintained separately from this public source repository.

Create and activate a Python environment, then install the backend dependencies.

```powershell
py -3.14 -m venv backend/.venv
backend\.venv\Scripts\Activate.ps1
python -m pip install -r backend/requirements.txt
```

Provide `GROQ_API_KEY` through a local environment variable or secret manager. `GROQ_CHAT_MODEL` is optional and defaults to `openai/gpt-oss-120b`. Set `FIREBASE_PROJECT_ID` for Firebase Admin access. Use Google Application Default Credentials for local development or set `GOOGLE_APPLICATION_CREDENTIALS` to a service-account file stored outside this repository. Never commit that file.

Start the backend from the repository root.

```powershell
python backend/app.py
```

This start command requires the compatible categorization artifacts above. It will not start successfully from a clean clone until they are supplied.

The local backend listens on loopback by default and exposes `/health`. The launcher in `Start-FinanceAI.ps1` is an evaluation helper for a local emulator setup.

## Connect the Android app

For an Android emulator, start the debug Flutter app with the host machine backend URL.

```powershell
flutter run --flavor production --debug --dart-define=FINANCEAI_BACKEND_BASE_URL=http://10.0.2.2:5000
```

For a physical phone on a trusted private Wi-Fi network, bind the backend to the computer's private IPv4 address using `FINANCEAI_DEV_BIND_HOST` and pass that same private host to `FINANCEAI_BACKEND_BASE_URL`. The endpoint policy permits plain HTTP only for debug builds on private development hosts. Release builds require HTTPS.

## Tests

```powershell
flutter test
python -m pytest backend/tests
```

Firestore security-rule tests run with the Firebase Emulator Suite.

```powershell
cd firestore_rules_tests
npm install
npm test
```

The npm test script starts the Firestore emulator using `firebase.rules-tests.json` and runs Node's built-in test runner.
