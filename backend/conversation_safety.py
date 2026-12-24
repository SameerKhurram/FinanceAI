"""Bounded checks for unverified conversational text and fact references.

These checks supplement the model instructions. They cannot classify every
possible natural-language claim, so personalized figures are rendered locally.
"""
import re

_SUBJECT = r"(?:spending|expenses?|income|salary|budget|savings|balance|cash flow|transactions?|purchases?|debt|goals?)"
_NUMBER = r"(?:\d[\d,.]*|zero|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|million|billion)"
_MONEY = r"(?:\b(?:pkr|rs|rupees?|dollars?|usd)\b\.?|[$£€₨])"
_CLAIM = re.compile(
    r"\byou(?:'ve| have| had)?\s+(?:spent|paid|earned|saved|received|purchased|"
    r"overspent|transferred|withdrawn|deposited)\b|"
    r"\byou (?:have|had|are at|were at)\s+(?:" + _MONEY + r"\s*)?" + _NUMBER + r"\b|"
    r"\byou(?:'re| are| were| have been)\s+(?:over|under|within|above|below)\s+(?:your\s+)?(?:budget|limit)\b|"
    r"\byour\s+(?:[a-z]+\s+){0,3}" + _SUBJECT +
    r"\s+(?:(?:has|have|had|increased|decreased|rose|fell|grew|exceeded|remains?|went|totaled|totals)\b|"
    r"(?:is|are|was|were)\s+(?:over|under|above|below|higher|lower|negative|positive|"
        r"high|low|stable|exceeded|on track|within|up|down|" + _MONEY + r"|" + _NUMBER + r")\b)|"
    r"\b(?:i|we)(?:'ve| have| already)?\s+(?:checked|updated|saved|transferred|deleted|paid|created|recorded|added)\s+(?:your|the|a|an)\s+(?:[a-z]+\s+){0,2}" + _SUBJECT + r"\b|"
    r"\b(?:i|we)(?:'ve| have)?\s+(?:transferred|withdrawn|deposited|paid)\b",
    re.I,
)
_PERSONAL_AMOUNT = re.compile(
    r"\b(?:your\s+(?:[a-z]+\s+){0,3}" + _SUBJECT +
    r"\s*[:=]|you\s+(?:are|were)\s+(?:at|down|up))\s*(?:" + _MONEY +
    r"\s*)?" + _NUMBER, re.I)
_MONEY_AMOUNT = re.compile(r"(?:" + _MONEY + r"\s*" + _NUMBER +
                           r"|" + _NUMBER + r"\s*(?:rupees?|dollars?)\b)", re.I)


_URDU_PERSONAL_CLAIM = re.compile(
    r"(?:آپ\s+نے|تم\s+نے|آپ\s+کا|آپ\s+کی|آپ\s+کے)[^.!؟۔\n]{0,80}"
    r"(?:خرچ\s*(?:کیے|کئے|کیا)|بچائے|کمائے|بجٹ\s*(?:سے\s*)?(?:زیادہ|کم))|"
    r"\b(?:aap ne|ap ne|tum ne)\b[^.!?\n]{0,80}\b(?:kharch kiye|kharch kiya|bachaye|kamaye)\b",
    re.I,
)


def unsupported_personal_claim(text):
    """Check asserted personal results, leaving general numbers and advice alone."""
    if _URDU_PERSONAL_CLAIM.search(text):
        return True
    for sentence in re.split(r"(?<=[.!?])\s+|\n", text):
        # A clearly conditional example may describe hypothetical spending.
        conditional = bool(re.match(
            r"\s*(?:if you (?:spent|paid|earned|saved|were)|suppose|imagine|for example|hypothetically)\b",
            sentence, re.I))
        if _PERSONAL_AMOUNT.search(sentence):
            if not conditional:
                return True
        for match in _CLAIM.finditer(sentence):
            prefix = sentence[:match.start()]
            descriptive = re.search(r"\b(?:where|what|how much|whether|if|when)\s*$", prefix, re.I)
            numeric = contains_literal_money(sentence) or re.search(r"\d\s*%|\bpercent\b", sentence, re.I)
            if not conditional and not (descriptive and not numeric):
                return True
    return False


def contains_literal_money(text):
    return bool(_MONEY_AMOUNT.search(text))
