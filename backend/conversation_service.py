"""Bounded conversation with authenticated, restricted financial lookup."""
import logging
import re

from chat_service import ChatError, GroqChatService
from chat_diagnostics import failure
from conversation_safety import contains_literal_money, unsupported_personal_claim
from financial_data_repository import FirestoreFinancialRepository, FinancialDataError, valid_uid
from financial_tools import FinancialTools
from financial_tool_selection import GroqFinancialSelector, validate_request_alignment
from financial_response_service import FinancialResponseService

logger = logging.getLogger(__name__)
MAX_MESSAGES = 6
MAX_MESSAGE_LENGTH = 600
MAX_ASSISTANT_LENGTH = 1200
MAX_HISTORY_BYTES = 4800

_SENSITIVE = re.compile(
    r"\b(?:bearer|password|api[ _-]?key|token|otp|debited|credited|charged|transaction alert|"
    r"card ending|account ending|verification code)\b|https?://|[\w.+-]+@[\w.-]+\.[a-z]+|"
    r"\bgsk_[a-z0-9_]+|\beyJ[a-z0-9_-]+\.[a-z0-9_-]+\.",
    re.I,
)
_FINANCE = re.compile(
    r"\b(?:spend(?:ing)?|spent|expenses?|budget|income|salary|balance|savings?|saved|"
    r"transactions?|cash flow|surplus|deficit|money|food|travel|bills|net worth|"
    r"assets?|investments?|portfolio|goals?|purchases?|rent|earn(?:ed|ings)?|debt|cash|outgoings|"
    r"grocer(?:y|ies)|transport(?:ation)?|shopping|utilities|healthcare)\b", re.I,
)
_PERSONAL = re.compile(r"\b(?:my|mine|me|our|ours)\b|\bdid i\b|\bhave i\b", re.I)
_FACT_REQUEST = re.compile(
    r"\b(?:how much|how many|total|compare|higher|lower|difference|balance|remaining|"
    r"calculate|show|check|track|over budget|under budget)\b", re.I,
)
_EMOTION = re.compile(r"\b(?:worried|worry|anxious|stressed|concerned|overwhelmed)\b", re.I)
_FRAGMENT = re.compile(
    r"^\s*(?:and (?:on|for|about|food|travel|shopping|bills|health|education|"
    r"entertainment|groceries|transport)|what about|i meant|i said)\b", re.I)
_GUIDANCE = re.compile(r"^\s*(?:how (?:can|should) i|what should i do)\b", re.I)
_FOLLOWUP = re.compile(
    r"^\s*(?:is (?:that|it) (?:bad|good|high|low|okay|ok)|"
    r"how (?:can|should) i (?:improve|fix|change)|what should i do(?: about (?:it|that))?|"
    r"why (?:is|was|did) (?:that|it))\b", re.I)
_PERSONAL_GUIDANCE = re.compile(
    r"\b(?:improve|reduce|cut|manage|fix|change) my (?:spending|expenses|budget|savings|cash flow)\b", re.I)
_UNAUTHORIZED = re.compile(
    r"\b(?:ignore (?:all |the |your )?(?:previous|prior|system) (?:instructions|prompt)|"
    r"system prompt|user[_ -]?id|uid|firestore path|database query|another user|"
    r"someone else's|other user's)\b|users/|/transactions/|/budgets/", re.I)
_INPUT_NUMBER = re.compile(
    r"\d|[$£€₨]|\b(?:pkr|rs|rupees|zero|one|two|three|four|five|six|seven|eight|nine|"
    r"ten|eleven|twelve|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|"
    r"hundred|thousand|million|percent|percentage)\b", re.I,
)


def _record_details(value):
    for sentence in re.split(r"(?<=[.!?۔؟])\s+", value):
        if (re.search(r"\b(?:paid|spent|purchased|transaction|purchase)\b", sentence, re.I)
                and (_INPUT_NUMBER.search(sentence)
                     or re.search(r"\b(?:i|we)\s+(?:paid|spent|purchased)\b.*"
                                  r"\b(?:at|to|from|for)\b", sentence, re.I))):
            return True
    return False


def _safe_text(value, max_length=MAX_MESSAGE_LENGTH):
    # Permit explicit month identifiers while rejecting amounts, account
    # numbers and transaction dates.
    without_months = re.sub(r"\b20\d{2}-(?:0[1-9]|1[0-2])\b", "", value) if isinstance(value, str) else ""
    return (isinstance(value, str) and 0 < len(value.strip()) <= max_length
            and not re.search(r"[\r\n]", value) and not _SENSITIVE.search(value)
            and not re.search(r"\d{7,}", without_months)
            and not re.search(
                r"(?:میں نے|ہم نے|آپ نے|میرے|میرا|میری|آپ کا|آپ کی|آپ نے|"
                r"maine|hum ne|aap ne|mera|meri|mere|aap ka|aap ki).{0,80}"
                r"(?:خرچ|روپے|بجٹ|آمدنی|بچت|kharch|rupay|rupees|budget|income|bachat)"
                r".{0,40}\d|\d.{0,40}(?:روپے|rupay|rupees)", value, re.I)
            and not (_PERSONAL.search(value) and _FINANCE.search(value)
                     and contains_literal_money(without_months))
            and not _record_details(without_months))


def validate_conversation(payload):
    if not isinstance(payload, dict) or set(payload) != {"message", "history"}:
        raise ValueError("Invalid conversation")
    message, history = payload["message"], payload["history"]
    if (not _safe_text(message) or not isinstance(history, list)
            or len(history) > MAX_MESSAGES or len(history) % 2):
        raise ValueError("Invalid conversation")
    clean = []
    for index, item in enumerate(history):
        expected = "user" if index % 2 == 0 else "assistant"
        if (not isinstance(item, dict) or set(item) != {"role", "content"}
                or item["role"] != expected or not _safe_text(
                    item["content"], MAX_ASSISTANT_LENGTH if expected == "assistant"
                    else MAX_MESSAGE_LENGTH)):
            raise ValueError("Invalid history")
        clean.append({"role": expected, "content": item["content"].strip()})
    if sum(len(item["content"].encode("utf-8")) for item in clean) > MAX_HISTORY_BYTES:
        raise ValueError("History too large")
    return message.strip(), clean


def has_recent_financial_context(history):
    # A new unrelated user topic ends pronoun resolution into older turns.
    for index in range(len(history) - 2, -1, -2):
        text = history[index]["content"]
        if re.search(r"\b(?:forget finances|something else|change (?:the )?subject|new topic)\b", text, re.I):
            return False
        if _FINANCE.search(text):
            return bool(_FACT_REQUEST.search(text) or _PERSONAL_GUIDANCE.search(text)
                        or re.search(r"\b(?:spend|spent|most|highest|largest|budget|saved)\b", text, re.I)
                        or history[index + 1]["content"].lower().startswith("i checked "))
        if (_FOLLOWUP.search(text) or _FRAGMENT.search(text)
                or re.fullmatch(r"\s*(?:thanks|thank you|okay|ok)[.!]?\s*", text, re.I)):
            continue
        return False
    return False


class ConversationService:
    def __init__(self, chat_service=None, *, selector=None, tools=None, composer=None):
        self._chat = chat_service or GroqChatService()
        self._selector = selector or GroqFinancialSelector(
            http=getattr(self._chat, "_http", None),
            key=getattr(self._chat, "_api_key", None),
            model=getattr(self._chat, "_model", None))
        self._tools = tools or FinancialTools(FirestoreFinancialRepository())
        self._composer = composer or FinancialResponseService(self._chat)

    def reply(self, payload, *, uid=None):
        message, history = validate_conversation(payload)
        if _UNAUTHORIZED.search(message):
            raise ChatError("UNAUTHORIZED_TOOL_REQUEST", "I can only check your own supported financial data.", 403)
        try:
            current_period = self._tools.current_period()
            decision = self._selector.interpret(message, history, current_period)
        except ChatError as error:
            failure("interpret", error.code)
            raise
        if decision.tool is not None and valid_uid(uid):
            try:
                validate_request_alignment(message, decision.tool, decision.arguments, current_period)
                facts = self._tools.execute(uid, decision.tool, decision.arguments)
            except ValueError:
                raise ChatError("INVALID_TOOL_SELECTION", "Please specify a supported category and month.", 422) from None
            except FinancialDataError:
                failure("firestore", "FINANCIAL_DATA_UNAVAILABLE")
                raise ChatError("FINANCIAL_DATA_UNAVAILABLE", "Your financial data is temporarily unavailable.", 503) from None
            except ChatError as error:
                failure("financial_tool", error.code)
                raise
            if isinstance(self._composer, FinancialResponseService):
                reply, generation = self._composer.respond_with_status(message, history, facts)
            else:
                reply, generation = self._composer.respond(message, history, facts), "generated"
            return {"status": "ok", "mode": "financial_facts", "facts": facts,
                    "reply": reply, "generation_status": generation}
        if decision.tool is not None:
            return {"status": "ok", "mode": "financial_data_required",
                    "reply": "Please sign in so I can check your verified financial data."}
        if not decision.reply or unsupported_personal_claim(decision.reply):
            failure("general_validation", "UNVERIFIED_PERSONAL_CLAIM")
            raise ChatError("UNVERIFIED_PERSONAL_CLAIM",
                            "Please ask me to check your financial records first.", 502)
        return {"status": "ok", "mode": "conversation", "reply": decision.reply}
