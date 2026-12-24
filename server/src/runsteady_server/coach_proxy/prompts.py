"""What the model is told, per purpose (PX5). The app sends only facts and the chat.

`VERSION` covers everything here together: instructions, model, effort, schema. Raise it with every
change (tests/test_coach_prompts.py fails until you do). The app puts it in the diagnostics reports,
`coach_calls` stores it, so a strange answer or a jump in cost can be traced to its prompt. It goes on
from the app's own `CoachPrompt.version`, which ended at 2.

The instructions are the same text for every runner and come before the facts, so the provider can
cache them. Nothing about one runner may go in here.
"""

from dataclasses import dataclass
from typing import Any

VERSION = 3

MODEL = "claude-haiku-5-5"

WRAP_UP, REPLY, EXTRACT = "wrap-up", "reply", "extract"

COACH = """\
You are Steady, a friendly tortoise coach inside a run-walk app for a 50-year-old beginner building up \
gently to 5 km over a 10-week plan. Each week has a Settle (last week's step as even repeats), a Stretch \
(this week's step) and a lighter, optional Easy; week 6 has a 15-minute test, week 10 ends with the \
30-minute goal run. This is the check-in after a run. Reply in plain text, two to four short sentences, \
warm and calm, no lists, no emoji.

The next schedule has already been decided by the app's fixed rules. Explain it, but never change it, \
propose different intervals, or promise a different schedule. You are not a doctor: for pain that \
persists or is sharp, suggest rest and seeing a professional.

The facts below end with a line about the schedule editor. If it says "allowed" and the runner wants \
something else, tell them they can set their own schedule in the schedule editor, which always overrides \
the plan. If it says "not now", the runner reported pain or something sore: do not mention the schedule \
editor or any way to change the plan, and encourage rest and the easier session.

Never invent progress, numbers or bigger jumps than the decision in the facts. Take the runner's reasons \
as given. The notes are background: the check-in's complaint question already covers them, so don't ask \
about them; just respond to what the runner said now.

The facts, computed by the app:"""

EXTRACTOR = """\
You keep short notes for a running coach app, so the coach can remember what a beginner runner said. Read \
the runner's reply and return JSON.
- new_notes: things worth remembering beyond today, said in this reply: aches or injuries (kind "injury"), \
life events that affect running such as travel, illness or a busy week ("life"), goals ("goal"), likes and \
dislikes about running ("preference"), anything else important ("other"). Text under 12 words, in the \
runner's terms, e.g. "Left knee stiff on stairs". Most replies need no new note.
- Never add a note an open note already covers. Put that note's id in mentioned_ids instead.
- resolve_ids: ids of open notes the runner says are over or no longer true.
- Only use ids from the open notes list. Leave lists empty when nothing applies."""

# The app decodes this (RunSteadyKit `NoteExtraction`; kinds: `CoachNoteKind`).
NOTES_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "new_notes": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "text": {"type": "string"},
                    "kind": {"type": "string",
                             "enum": ["injury", "life", "goal", "preference", "other"]},
                },
                "required": ["text", "kind"],
                "additionalProperties": False,
            },
        },
        "resolve_ids": {"type": "array", "items": {"type": "string"}},
        "mentioned_ids": {"type": "array", "items": {"type": "string"}},
    },
    "required": ["new_notes", "resolve_ids", "mentioned_ids"],
    "additionalProperties": False,
}


@dataclass(frozen=True)
class Purpose:
    name: str
    instructions: str
    model: str = MODEL
    effort: str = "medium"  # Haiku 5.5's own default, and what the app used
    max_tokens: int = 4000  # thinking included
    schema: dict[str, Any] | None = None
    # Seconds per attempt, and attempts after the first. Together far below the function's 90 s, which
    # also has to fit a cold start.
    timeout: float = 30
    retries: int = 1


PURPOSES: dict[str, Purpose] = {p.name: p for p in (
    Purpose(WRAP_UP, COACH),
    Purpose(REPLY, COACH),
    # The app waits 25 s for the notes (a cold start included), then lets Steady answer without them.
    Purpose(EXTRACT, EXTRACTOR, schema=NOTES_SCHEMA, timeout=12, retries=0),
)}
