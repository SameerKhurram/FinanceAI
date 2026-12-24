"""Production-only Render entry point. Never load Flask before validation."""

import json
import os

PRODUCTION_PROJECT = "financeai-52905"


def initialize_production_firebase():
    if os.environ.get("FIREBASE_PROJECT_ID", "").strip() != PRODUCTION_PROJECT:
        raise RuntimeError("Production requires the production Firebase project.")
    # Emulator mode disables normal token signature verification.
    if any(os.environ.get(name) for name in (
        "FIREBASE_AUTH_EMULATOR_HOST", "FIRESTORE_EMULATOR_HOST",
    )):
        raise RuntimeError("Firebase emulators are forbidden in production.")
    path = os.environ.get("GOOGLE_APPLICATION_CREDENTIALS", "").strip()
    if not path:
        raise RuntimeError("A production Firebase credential secret file is required.")
    try:
        with open(path, encoding="utf-8") as credential_file:
            credential = json.load(credential_file)
    except (OSError, ValueError, TypeError):
        raise RuntimeError("Unable to read the Firebase credential secret file.") from None
    if (not isinstance(credential, dict)
            or credential.get("type") != "service_account"
            or credential.get("project_id") != PRODUCTION_PROJECT):
        raise RuntimeError("Firebase credential does not match the production project.")

    import firebase_admin
    from firebase_admin import credentials

    # Avoid inheriting a previously initialized default app from another project.
    try:
        firebase_admin.get_app()
    except ValueError:
        pass
    else:
        raise RuntimeError("A Firebase default app already exists.")
    try:
        # Bind the validated JSON directly, avoiding a second credential-file read.
        certificate = credentials.Certificate(credential)
        firebase_admin.initialize_app(certificate, options={"projectId": PRODUCTION_PROJECT})
    except Exception:
        raise RuntimeError("Unable to initialize production Firebase credentials.") from None


initialize_production_firebase()

from app import app  # noqa: E402
