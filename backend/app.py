"""FinanceAI local-development Flask API."""

from datetime import date
import ipaddress
import logging
import math
import os
import time
import uuid

from flask import Flask, g, jsonify, request
from werkzeug.exceptions import BadRequest, RequestEntityTooLarge

from categorization_service import CategorizationError, CategorizationService
from chat_service import ChatError, GroqChatService
from chat_diagnostics import request_id
from chat_intent_service import GroqIntentService, reference_month, validate_context, validate_intent
from conversation_service import ConversationService
from financial_explanation_service import FinancialExplanationService
from firebase_auth_service import FirebaseAuthError, FirebaseAuthService
from financial_summary import SummaryValidationError, validate_summary
from prediction_service import PredictionError, predict_next_month


def create_app(*, categorization_service=None, chat_service=None, auth_service=None,
               rate_limiter=None, intent_service=None, explanation_service=None,
               conversation_service=None):
    app = Flask(__name__)
    app.logger.setLevel(logging.INFO)
    app.config["TODAY_PROVIDER"] = date.today
    app.extensions["categorization_service"] = categorization_service or CategorizationService()
    app.extensions["chat_service"] = chat_service or GroqChatService()
    app.extensions["conversation_service"] = conversation_service or ConversationService(
        app.extensions["chat_service"])
    app.extensions["intent_service"] = intent_service or GroqIntentService()
    app.extensions["explanation_service"] = explanation_service or FinancialExplanationService()
    app.extensions["auth_service"] = auth_service or FirebaseAuthService()
    app.extensions["chat_rate_limiter"] = rate_limiter or UserRateLimiter()

    @app.get("/health")
    def health():
        return jsonify(status="ok"), 200

    @app.before_request
    def bound_chat_request_size():
        # Bound all JSON endpoints that accept user-supplied content.
        if request.endpoint in {"chat", "chat_intent", "chat_explanation", "chat_conversation", "categorize_expense", "next_month_prediction"}:
            request.max_content_length = 32 * 1024
        if request.endpoint == "chat_conversation":
            g.conversation_id = uuid.uuid4().hex
            g.conversation_started = time.monotonic()
            g.conversation_token = request_id.set(g.conversation_id)

    @app.after_request
    def log_conversation_status(response):
        if request.endpoint == "chat_conversation" and hasattr(g, "conversation_id"):
            response.headers["X-Request-ID"] = g.conversation_id
            body = response.get_json(silent=True) if response.status_code >= 400 else None
            code = body.get("code", "HTTP_ERROR") if isinstance(body, dict) else "OK"
            if not isinstance(code, str) or not code.isupper() or len(code) > 64:
                code = "HTTP_ERROR"
            app.logger.info("conversation_request id=%s status=%s code=%s duration_ms=%s",
                            g.conversation_id, response.status_code, code,
                            round((time.monotonic() - g.conversation_started) * 1000))
        return response

    @app.teardown_request
    def clear_conversation_id(error):
        if hasattr(g, "conversation_token"):
            request_id.reset(g.conversation_token)

    @app.post("/api/v1/chat/conversation")
    def chat_conversation():
        uid, error = _chat_user(app)
        if error:
            return error
        if not app.extensions["chat_rate_limiter"].allow(uid):
            return _chat_error("RATE_LIMITED", "Too many chat requests. Please wait and try again."), 429
        try:
            payload = request.get_json(silent=True)
            return jsonify(app.extensions["conversation_service"].reply(payload, uid=uid)), 200
        except (ValueError, TypeError):
            return _chat_error("INVALID_CONVERSATION", "Please shorten or rephrase the conversation."), 400
        except ChatError as error:
            return _chat_error(error.code, error.public_message), error.http_status
        except RequestEntityTooLarge:
            return _chat_error("REQUEST_TOO_LARGE", "The request is too large."), 413
        except Exception:
            app.logger.error("Conversation request failed")
            return _chat_error("CONVERSATION_UNAVAILABLE", "Conversation is temporarily unavailable."), 502

    @app.post("/api/v1/chat/explain")
    def chat_explanation():
        uid, error = _chat_user(app)
        if error:
            return error
        if not app.extensions["chat_rate_limiter"].allow(uid):
            return _chat_error("RATE_LIMITED", "Too many chat requests. Please wait and try again."), 429
        try:
            reply = app.extensions["explanation_service"].explain(request.get_json(silent=True))
            return jsonify(reply=reply), 200
        except (ValueError, TypeError):
            return _chat_error("INVALID_EXPLANATION", "The explanation data is invalid."), 400
        except Exception:
            app.logger.error("Financial explanation failed")
            return _chat_error("EXPLANATION_UNAVAILABLE", "The explanation is temporarily unavailable."), 502

    @app.post("/api/v1/chat/intent")
    def chat_intent():
        uid, error = _chat_user(app)
        if error:
            return error
        if not app.extensions["chat_rate_limiter"].allow(uid):
            return _chat_error("RATE_LIMITED", "Too many chat requests. Please wait and try again."), 429
        try:
            payload = request.get_json(silent=True)
            if not isinstance(payload, dict) or set(payload) - {"message", "context", "reference_date"}:
                raise ValueError()
            message = payload.get("message")
            if not isinstance(message, str) or not 1 <= len(message.strip()) <= 500:
                raise ValueError()
            reference = payload.get("reference_date")
            if reference is not None:
                reference_month(reference)
            context = validate_context(payload.get("context"), reference)
        except (ValueError, TypeError):
            return _chat_error("INVALID_INTENT_REQUEST", "Invalid intent request."), 400
        try:
            service = app.extensions["intent_service"]
            result = (service.interpret(message.strip(), context, reference)
                      if reference is not None else service.interpret(message.strip(), context))
            return jsonify(intent=validate_intent(result, reference)), 200
        except ValueError:
            return _chat_error("INVALID_INTENT_REQUEST", "Invalid intent request."), 400
        except ChatError as error:
            return _chat_error(error.code, error.public_message), error.http_status
        except Exception:
            app.logger.error("Chat intent request failed")
            return _chat_error("PROVIDER_ERROR", "Intent service unavailable."), 502

    @app.post("/api/v1/chat")
    def chat():
        if not request.is_json:
            return _chat_error("MALFORMED_JSON", "A JSON request body is required."), 400
        try:
            payload = request.get_json(silent=False)
        except BadRequest:
            return _chat_error("MALFORMED_JSON", "A valid JSON request body is required."), 400
        except RequestEntityTooLarge:
            return _chat_error("REQUEST_TOO_LARGE", "The request is too large."), 413
        if not isinstance(payload, dict):
            return _chat_error("INVALID_REQUEST", "A JSON object is required."), 400
        if set(payload) - {"message", "summary"} or "message" not in payload:
            return _chat_error("INVALID_REQUEST", "Only message and summary fields are accepted."), 400
        message = payload.get("message")
        if not isinstance(message, str):
            return _chat_error("INVALID_MESSAGE", "Message must be text."), 400
        message = message.strip()
        if not message:
            return _chat_error("INVALID_MESSAGE", "Message cannot be empty."), 400
        if len(message) > 2000:
            return _chat_error("MESSAGE_TOO_LONG", "Message must be 2000 characters or fewer."), 400
        summary = None
        if "summary" in payload:
            try:
                summary = validate_summary(payload["summary"])
            except SummaryValidationError as error:
                return _chat_error("INVALID_SUMMARY", str(error)), 400

        header = request.headers.get("Authorization", "")
        scheme, separator, token = header.partition(" ")
        if not separator or scheme.lower() != "bearer" or not token.strip() or " " in token.strip():
            return _chat_error("UNAUTHENTICATED", "A valid Firebase bearer token is required."), 401
        try:
            uid = app.extensions["auth_service"].verify_token(token.strip())
        except FirebaseAuthError as error:
            status = 503 if error.unavailable else 401
            code = "AUTH_UNAVAILABLE" if error.unavailable else "UNAUTHENTICATED"
            detail = "Authentication is temporarily unavailable." if error.unavailable else "The Firebase token is invalid or expired."
            return _chat_error(code, detail), status
        except Exception:
            app.logger.error("Firebase token verification failed")
            return _chat_error("AUTH_UNAVAILABLE", "Authentication is temporarily unavailable."), 503

        if not app.extensions["chat_rate_limiter"].allow(uid):
            return _chat_error("RATE_LIMITED", "Too many chat requests. Please wait and try again."), 429
        try:
            if summary is None:
                reply = app.extensions["chat_service"].reply(message)
            else:
                reply = app.extensions["chat_service"].reply(message, summary=summary)
            if not isinstance(reply, str) or not reply.strip():
                return _chat_error("INVALID_CHAT_RESPONSE", "The assistant is temporarily unavailable."), 502
            reply = reply.strip()
            return jsonify(reply=reply), 200
        except ChatError as error:
            return _chat_error(error.code, error.public_message), error.http_status
        except Exception:
            app.logger.error("Chat provider request failed")
            return _chat_error("PROVIDER_ERROR", "The assistant is temporarily unavailable."), 502

    @app.post("/api/categorize")
    def categorize_expense():
        auth_error = _authenticate_request(app)
        if auth_error:
            return auth_error
        if not request.is_json:
            return jsonify(status="error", code="MALFORMED_JSON", message="A valid JSON body is required."), 400
        try:
            payload = request.get_json(silent=False)
        except BadRequest:
            return jsonify(status="error", code="MALFORMED_JSON", message="A valid JSON body is required."), 400
        if not isinstance(payload, dict):
            return jsonify(status="error", code="INVALID_REQUEST", message="A JSON object is required."), 400
        if set(payload) - {"description", "amount"}:
            return jsonify(status="error", code="INVALID_REQUEST", message="Only description and amount fields are accepted."), 400
        amount = payload.get("amount")
        if amount is not None and (isinstance(amount, bool) or not isinstance(amount, (int, float)) or not math.isfinite(amount) or amount < 0):
            return jsonify(status="error", code="INVALID_AMOUNT", message="Amount must be a finite non-negative number."), 400
        try:
            return jsonify(app.extensions["categorization_service"].categorize(payload.get("description"))), 200
        except CategorizationError as error:
            if error.http_status == 500:
                app.logger.exception("Categorization request failed")
            return jsonify(error.response()), error.http_status
        except Exception:
            app.logger.exception("Categorization request failed")
            return jsonify(status="error", code="CATEGORIZATION_FAILED", message="Unable to categorize this expense right now."), 500

    @app.post("/api/v1/predictions/next-month")
    def next_month_prediction():
        auth_error = _authenticate_request(app)
        if auth_error:
            return auth_error
        if not request.is_json:
            return jsonify(status="error", code="MALFORMED_JSON", message="A valid JSON body is required."), 400
        try:
            payload = request.get_json(silent=False)
        except BadRequest:
            return jsonify(status="error", code="MALFORMED_JSON", message="A valid JSON body is required."), 400
        if not isinstance(payload, dict):
            return jsonify(status="error", code="INVALID_REQUEST", message="A JSON object is required."), 400
        if set(payload) != {"monthly_spending"}:
            return jsonify(status="error", code="INVALID_REQUEST", message="Only monthly_spending is accepted."), 400
        try:
            result = predict_next_month(payload, today=app.config["TODAY_PROVIDER"]())
            return jsonify(result), 200
        except PredictionError as error:
            return jsonify(error.response()), error.http_status
        except Exception:
            app.logger.exception("Prediction request failed")
            return jsonify(status="error", code="PREDICTION_FAILED", message="Unable to generate a prediction right now."), 500

    return app


def _chat_error(code, message):
    return jsonify(status="error", code=code, message=message)


def _chat_user(app):
    header = request.headers.get("Authorization", "")
    scheme, separator, token = header.partition(" ")
    if not separator or scheme.lower() != "bearer" or not token.strip() or " " in token.strip():
        return None, (_chat_error("UNAUTHENTICATED", "A valid Firebase bearer token is required."), 401)
    try:
        return app.extensions["auth_service"].verify_token(token.strip()), None
    except FirebaseAuthError as error:
        status = 503 if error.unavailable else 401
        code = "AUTH_UNAVAILABLE" if error.unavailable else "UNAUTHENTICATED"
        return None, (_chat_error(code, "Authentication is unavailable or invalid."), status)
    except Exception:
        app.logger.error("Firebase token verification failed")
        return None, (_chat_error("AUTH_UNAVAILABLE", "Authentication is temporarily unavailable."), 503)


def _authenticate_request(app):
    header = request.headers.get("Authorization", "")
    scheme, separator, token = header.partition(" ")
    if not separator or scheme.lower() != "bearer" or not token.strip() or " " in token.strip():
        return _chat_error("UNAUTHENTICATED", "A valid Firebase bearer token is required."), 401
    try:
        app.extensions["auth_service"].verify_token(token.strip())
    except FirebaseAuthError as error:
        status = 503 if error.unavailable else 401
        code = "AUTH_UNAVAILABLE" if error.unavailable else "UNAUTHENTICATED"
        detail = "Authentication is temporarily unavailable." if error.unavailable else "The Firebase token is invalid or expired."
        return _chat_error(code, detail), status
    except Exception:
        app.logger.error("Firebase token verification failed")
        return _chat_error("AUTH_UNAVAILABLE", "Authentication is temporarily unavailable."), 503
    return None


class UserRateLimiter:
    """Small in-memory sliding-window limiter for a single-process demo."""

    def __init__(self, *, limit=10, window_seconds=60, clock=None):
        from collections import defaultdict, deque
        import time

        self._events = defaultdict(deque)
        self._limit = limit
        self._window = window_seconds
        self._clock = clock or time.monotonic

    def allow(self, uid):
        now = self._clock()
        events = self._events[uid]
        while events and now - events[0] >= self._window:
            events.popleft()
        if len(events) >= self._limit:
            return False
        events.append(now)
        return True


app = create_app()


def _development_bind_host():
    """Bind to loopback by default; opt in only to a specific private LAN IP."""
    host = os.getenv("FINANCEAI_DEV_BIND_HOST", "127.0.0.1").strip()
    if host == "127.0.0.1":
        return host
    try:
        address = ipaddress.ip_address(host)
    except ValueError as error:
        raise RuntimeError("FINANCEAI_DEV_BIND_HOST must be a private IPv4 address.") from error
    if address.version != 4 or not address.is_private or address.is_loopback or address.is_unspecified:
        raise RuntimeError("FINANCEAI_DEV_BIND_HOST must be a specific private IPv4 address.")
    return host


if __name__ == "__main__":
    app.run(host=_development_bind_host(), port=5000, debug=False)
