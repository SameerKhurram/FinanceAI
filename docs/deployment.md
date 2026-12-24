# FinanceAI deployment notes

## Backend

The production backend is hosted and maintained separately from this public application source repository. The repository's backend source includes a production WSGI entry point named `render_prod_wsgi.py`, and `requirements-render.txt` includes backend requirements plus Gunicorn. The two trained categorization artifacts are excluded from this repository. Any new deployment must provide compatible artifacts from an authorized training workflow. When the Render service root directory is `backend`, the corresponding commands are:

```text
Build: pip install -r requirements-render.txt
Start: gunicorn render_prod_wsgi:app
```

Use Python 3.14.5 as specified in `backend/.python-version`. The production WSGI entry point requires `FIREBASE_PROJECT_ID` to identify the production project and `GOOGLE_APPLICATION_CREDENTIALS` to point to a Firebase Admin service-account JSON file supplied through Render's secret-file mechanism. It rejects Firebase emulator environment variables. Set `GROQ_API_KEY` as a Render secret. `GROQ_CHAT_MODEL` is optional.

The Flask health endpoint is `/health`. Confirm the service URL, environment, health response, deployment branch, and Render dashboard settings before describing a live deployment. No Render dashboard settings or secret values are stored in this repository.

## Android client

The Android production flavor is configured through Gradle product flavors and the production `google-services.json`. Set `FINANCEAI_BACKEND_BASE_URL` to the HTTPS address of the deployed backend when building a non-debug app. The endpoint policy rejects HTTP in non-debug builds. The debug launcher intentionally targets a local backend and is for evaluation use.

Android release signing must use a release keystore configured outside the public repository. The current Android Gradle configuration uses the debug signing configuration for its release build type, so configure and verify release signing before distributing a public release APK. Keep keystore files and passwords out of source control.

## Firebase

Firebase Authentication and Cloud Firestore are part of the app architecture. Confirm Authentication providers and Firestore rules in the intended Firebase project. Review rule changes against emulator tests before deploying them. Keep Firebase Admin credentials server-side and use an appropriate secret manager.

## Deployment status

Deployment source files describe how the backend can be started on Render. They do not prove the current live state of a Render service, its configured secrets, its deployment trigger, or its cold-start behavior. Verify those details in the Render dashboard and from a device outside the development machine.
