"""Sanitized conversation diagnostics. Values are server-defined codes only."""
from contextvars import ContextVar
import logging

request_id = ContextVar("conversation_request_id", default="-")
logger = logging.getLogger("financeai.chat_diagnostics")


def failure(stage, code):
    logger.warning("conversation_stage=%s code=%s request_id=%s", stage, code, request_id.get())
