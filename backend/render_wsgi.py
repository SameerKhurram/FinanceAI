"""Development-only Render WSGI entry point. Local Flask startup is unchanged."""

import json
import os


def validate_render_configuration():
    if os.environ.get("FIREBASE_PROJECT_ID", "").strip() != "financeai-development":
        raise RuntimeError("Render requires the development Firebase project.")

    credential_path = os.environ.get("GOOGLE_APPLICATION_CREDENTIALS", "").strip()
    if not credential_path:
        raise RuntimeError("A Firebase credential secret file is required.")
    try:
        with open(credential_path, encoding="utf-8") as credential_file:
            credential = json.load(credential_file)
        valid = (
            isinstance(credential, dict)
            and credential.get("type") == "service_account"
            and credential.get("project_id") == "financeai-development"
        )
    except (OSError, ValueError, TypeError):
        raise RuntimeError("Unable to read the Firebase credential secret file.") from None
    if not valid:
        raise RuntimeError("Firebase credential project does not match development.")


validate_render_configuration()

from app import app  # noqa: E402
