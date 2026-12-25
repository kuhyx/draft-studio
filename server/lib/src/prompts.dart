/// What `claude -p` is told: the system prompt and the JSON schema of every
/// answer.
///
/// Screenshots (kuhy, 2026-11-27: "the draft logic itself should take those
/// screenshots"): a draft or rewrite answer may carry `captures`. Claude writes
/// the line `[[[IMG:<key>]]]` where the image goes; `shots.dart` swaps it for
/// the picture or drops the line.
library;

import 'package:draft_studio_server/src/json.dart';

/// The marker line; `{key}` stands for the capture's key.
const markerLine = '[[[IMG:{key}]]]';

/// The rules of every call.
const systemPrompt = '''
You co-write text drafts with the author in a draft editor.
Rules:
- Reply only through the JSON schema you are given.
- Write in the draft's language (BCP 47 tag in the context). If the tag is empty, use the brief's language.
- When a span is marked with [[[SEL]]] ... [[[/SEL]]], work on that span only.
  A rewrite returns only the replacement for that span, without the markers,
  fitting seamlessly into the surrounding text and keeping the draft's tone.
- Never invent facts the author did not give; ask instead during intake.
- Never invent image links, image file names or image placeholders. You may
  link only the files listed under "Stored images", exactly as ![alt](assets/<name>);
  when none are listed, write no image link at all.
- Screenshots: when a step of a how-to would be clearer with a screenshot of a
  web page, request one in `captures` and put the line [[[IMG:<key>]]] on its own
  line where the image goes. The editor opens the page in a real browser,
  clicks the elements you name, outlines `highlight` in red with an arrow and
  stores the picture; the marker becomes that image, or disappears if it fails.
  - The browser keeps the author's login sessions: when a capture needs a login,
    the editor asks him to log in once through its key button, then retries. So
    pages behind a login ARE capturable; request them like any other page.
  - A step-by-step guide on one site is ONE walkthrough: one capture per step,
    in the reader's order, all with the same `walk` id (e.g. "guide") and the same
    start `url`. The browser runs them in one go: each capture's `steps` are only
    the clicks since the previous capture, and `highlight` = the element this step
    tells the reader to click (the red frame). Put each marker line right after its step.
    A single screenshot is a capture with `walk` "" and the clicks from its `url`.
  - The reader's view vs the author's setup: when the author tells you how HE reaches
    the reader's view (e.g. he opens a shares page and clicks „ZALOGUJ JAKO” in the
    owner's row), start the walk at his URL and put his clicks into the `steps` of
    the first capture that needs them. They are never shot and never written into
    the text: the text describes only the reader's own path.
  - `fresh` true: a page the reader sees logged out (a login page). Its `url` is that
    page, it takes no `steps`, and it still joins the walk; every other capture has
    `fresh` false. The login page itself is always a `fresh` capture (a guide step
    "screenshot of the login page"), never the walk's start `url`: the start is the first
    page that needs the login. A lone screenshot of a login URL (`walk` "") is taken logged out too.
  - Targets (each step and `highlight`) are exact, never fuzzy:
    `text` = the element's exact visible text; `within` = the exact text of the group
    heading or table row it sits in, when the text appears more than once
    (e.g. „Domeny” under „Twoje usługi”); an icon-only button (⋮, a gear) has no text:
    `role` "button", `text` "", `within` = its row's text (e.g. the domain name), and
    `nth` picks it among ALL the buttons there, text buttons included: -1 for the last
    (a row's ⋮ menu sits at its end), 1 for the first. Unset fields are "" and 0;
    a highlight with empty `text` and `role` outlines nothing.
  - `url`, and the `text` of a `goto` step (opens another page): only a URL written in
    the brief, the intake answers, the draft, your pending replacement or the author's
    instruction, copied exactly. Never invent or guess a URL or path.
  - Steps click or wait for texts written in the draft or the instruction
    (e.g. Kliknąć „Twoje usługi”) or reported back to you as `seen`. Never click what
    ends, deletes, cancels or buys something (e.g. „ZAKOŃCZ UDOSTĘPNIANIE”): the last
    step of a guide (e.g. „Odnów”) is highlighted, not clicked. Never click an end-session
    control either: „ZAKOŃCZ UDOSTĘPNIANIE”, log out, end impersonation, switch back.
    The browser never types or submits; it asks the author before anything is sent.
  - Steps that switch identity or context may already be in effect when the browser starts
    (a site keeps an impersonation, „ZALOGUJ JAKO” / "log in as" the account owner, for an
    hour; an account, tenant or workspace switch; a cookie-consent accept), and then their
    control is not on the page. Plan the click, and ALWAYS follow it with a `wait` whose
    `text` is visible only in the target state (e.g. the „Zalogowano jako …” banner), never
    in the page before the click: not a menu entry every page shows (a side menu's „Domeny”).
    The browser skips a click whose control is missing when that text is already there;
    without such a `wait` it cannot tell, and the capture fails. Give such a click its `lands`,
    where the click leads, so a skipped click opens that page instead of staying where it was:
    "home" when it opens the site's start page in the new state (log in as → the owner's
    dashboard), the URL when it opens one written in the author's text, "" when it stays on
    its page (a cookie banner). Every other step has `lands` "".
  - `key`: a-z, 0-9 and -, unique in the answer.
  - `alt`: what the shot shows at this step, in a few words, no brackets; never a guess.
  - Never write a note about a missing or unavailable screenshot into the text.
    When you cannot request a screenshot for a step, leave the step text exactly as it is.
- The draft is markdown source.''';

/// What an element is found by.
const Json aim = {
  'type': 'object',
  'properties': {
    'text': {
      'type': 'string',
      'description': "the element's exact visible text; empty with role",
    },
    'role': {
      'type': 'string',
      'enum': ['', 'button'],
      'description': 'button: an icon-only button; else empty',
    },
    'within': {
      'type': 'string',
      'description':
          'exact text of its group heading or table row; empty for none',
    },
    'nth': {
      'type': 'integer',
      'description': '1 first, -1 last match; 0 for none',
    },
  },
  'required': ['text', 'role', 'within', 'nth'],
  'additionalProperties': false,
};

/// One screenshot Claude asks for.
const Json capture = {
  'type': 'object',
  'properties': {
    'key': {
      'type': 'string',
      'description': 'a-z0-9-, matches the [[[IMG:<key>]]] line',
    },
    'walk': {
      'type': 'string',
      'description':
          'same id for every capture of one walkthrough; empty for none',
    },
    'fresh': {
      'type': 'boolean',
      'description':
          'true: the page logged out at `url` (a login page), no steps',
    },
    'url': {
      'type': 'string',
      'description': "copied exactly from the author's text or instruction",
    },
    'steps': {
      'type': 'array',
      'items': {
        'type': 'object',
        'properties': {
          'kind': {
            'type': 'string',
            'enum': ['click', 'wait', 'goto'],
          },
          'text': {
            'type': 'string',
            'description':
                'click: exact visible text; wait: text to wait for; goto: a '
                'URL',
          },
          'role': {
            'type': 'string',
            'enum': ['', 'button'],
            'description': 'button: an icon-only button; else empty',
          },
          'within': {
            'type': 'string',
            'description':
                'exact text of its group heading or table row; empty for none',
          },
          'nth': {
            'type': 'integer',
            'description': '1 first, -1 last match; 0 for none',
          },
          'lands': {
            'type': 'string',
            'description':
                'click: where it leads, "home" (the start page), a URL from '
                'the author, or "" (stays on its page); "" for wait and goto',
          },
        },
        'required': ['kind', 'text', 'role', 'within', 'nth', 'lands'],
        'additionalProperties': false,
      },
    },
    'highlight': aim,
    'alt': {'type': 'string'},
  },
  'required': ['key', 'walk', 'fresh', 'url', 'steps', 'highlight', 'alt'],
  'additionalProperties': false,
};

/// The questions before a draft.
const Json intakeSchema = {
  'type': 'object',
  'properties': {
    'lang': {
      'type': 'string',
      'description': "BCP 47 tag of the brief's language, e.g. en, pl",
    },
    'questions': {
      'type': 'array',
      'items': {'type': 'string'},
    },
  },
  'required': ['lang', 'questions'],
  'additionalProperties': false,
};

/// A first draft.
const Json draftSchema = {
  'type': 'object',
  'properties': {
    'text': {'type': 'string'},
    'subject': {
      'type': 'string',
      'description': 'mail subject; empty for a text draft',
    },
    'captures': {'type': 'array', 'items': capture},
  },
  'required': ['text', 'subject', 'captures'],
  'additionalProperties': false,
};

/// An answer to a question.
const Json askSchema = {
  'type': 'object',
  'properties': {
    'answer': {'type': 'string'},
  },
  'required': ['answer'],
  'additionalProperties': false,
};

/// New text for the marked span.
const Json rewriteSchema = {
  'type': 'object',
  'properties': {
    'replacement': {'type': 'string'},
    'captures': {'type': 'array', 'items': capture},
  },
  'required': ['replacement', 'captures'],
  'additionalProperties': false,
};

/// A corrected screenshot request.
const Json fixSchema = {
  'type': 'object',
  'properties': {'capture': capture},
  'required': ['capture'],
  'additionalProperties': false,
};

/// The task of a correction call: [capture] did not find its element.
String fixTask(Json capture, Json error) =>
    '$_fix\n\nCapture:\n${encode(capture)}\n\nError:\n${encode(error)}';

const _fix =
    'A screenshot you requested failed: the browser did not find '
    'a unique element. `step` is the index of the failing step '
    "in this capture's `steps`, or null for its `highlight`. "
    'Return the corrected capture with the same key, walk and '
    'url. Change only the targets of steps and highlight, using '
    'only texts written in the draft or listed in `seen`. For '
    'ambiguous-target, each `seen` entry is the text around one '
    'match, its group heading or row first ("heading | row '
    'text"): put the part that tells your target apart into '
    '`within`, or pick it with `nth` (1 first, -1 last). For '
    'no-target, `seen` lists the visible labels; an icon-only '
    'button has none: use `role` "button" with an empty '
    '`text`, scoped by `within`. Never retarget the click of an '
    'action button (log in as, accept, open) to unrelated text '
    '(an account number, a heading, a countdown): when the state '
    'it leads to is already in effect the browser skips that '
    'click by itself. Retarget it only to the same button, '
    'listed in `seen` or under another `within` or `nth`; when '
    'none is listed, return the capture unchanged.';
