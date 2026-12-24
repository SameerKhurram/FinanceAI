"""Firebase ID-token verification using server application credentials."""

import os
import logging


_logger = logging.getLogger(__name__)


class FirebaseAuthError(Exception):
    def __init__(self, *, unavailable=False):
        self.unavailable = unavailable
        super().__init__("Firebase authentication failed")


class FirebaseAuthService:
    def __init__(self, *, verifier=None):
        self._verifier = verifier

    def verify_token(self, token):
        try:
            verifier = self._verifier or self._firebase_verifier()
            claims = verifier(token)
            uid = claims.get("uid") if isinstance(claims, dict) else None
            if not isinstance(uid, str) or not uid:
                raise FirebaseAuthError()
            return uid
        except FirebaseAuthError:
            raise
        except Exception as error:
            # Log only the exception type: never log the bearer token or SDK error text.
            _logger.error(
                "Firebase token verification unavailable (exception_type=%s)",
                type(error).__name__,
            )
            try:
                from firebase_admin import auth
                if isinstance(error, (auth.ExpiredIdTokenError, auth.InvalidIdTokenError,
                                      auth.RevokedIdTokenError, auth.UserDisabledError)):
                    raise FirebaseAuthError() from None
            except ImportError:
                pass
            # Credential or SDK initialization failures are service configuration errors.
            raise FirebaseAuthError(unavailable=True) from None

    @staticmethod
    def _firebase_verifier():
        import firebase_admin
        from firebase_admin import auth, credentials

        try:
            firebase_app = firebase_admin.get_app()
        except ValueError:
            project_id = os.getenv("FIREBASE_PROJECT_ID") or None
            firebase_app = firebase_admin.initialize_app(
                credentials.ApplicationDefault(),
                options={"projectId": project_id} if project_id else None,
            )
        return lambda token: auth.verify_id_token(token, app=firebase_app)
