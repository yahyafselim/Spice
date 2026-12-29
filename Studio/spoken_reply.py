"""Select a complete-sentence excerpt when a Studio reply is too long to read aloud."""
import re

FULL_REPLY_LIMIT = 850
HIGHLIGHTS_LIMIT = 600
CHAT_CUE = "The full reply is in chat."
_SENTENCE = re.compile(r"""[.!?](?:["'”’)]*)(?=\s|$)|[。！？](?:[」』”’）]*)""")


def for_playback(spoken_text):
    """Return the narration and whether it was shortened."""
    text = spoken_text.strip()
    if not text:
        return CHAT_CUE, True
    if len(text) <= FULL_REPLY_LIMIT:
        return text, False

    budget = HIGHLIGHTS_LIMIT - len(CHAT_CUE) - 1
    end = 0
    for boundary in _SENTENCE.finditer(text):
        if boundary.end() > budget:
            break
        end = boundary.end()
    if end == 0:
        return CHAT_CUE, True
    return f"{text[:end].rstrip()} {CHAT_CUE}", True


def narration_parts(text, limit=420):
    """Deliver the opening sentence first and keep later batches within the voice limit."""
    first = True
    while text:
        ends = [m.end() for m in _SENTENCE.finditer(text) if m.end() <= limit]
        if ends:
            end = ends[0] if first else ends[-1]
        elif len(text) <= limit:
            end = len(text)
        else:
            space = text.rfind(" ", 0, limit + 1)
            end = space if space > 0 else limit
        yield text[:end].strip()
        text = text[end:].lstrip()
        first = False
