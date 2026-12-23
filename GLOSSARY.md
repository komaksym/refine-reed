# Polish Writing Assistant

Real-time Polish proofreading, natural-language rewriting, and ongoing writing coaching for everyday text input. It detects Polish errors as you type and turns accepted fixes into weekly learning feedback.

## Language

**Typing Watcher**:
An always-on background observer that checks the active text field after a short typing pause, without requiring a manual on/off toggle.
_Avoid_: Keylogger, listener, toggleable checker

**App Exclusion List**:
The set of applications and sensitive fields—such as terminals, code editors, and password inputs—where the **Typing Watcher** stays silent.
_Avoid_: Blocklist, ignore list, denylist

**Language Gate**:
The local filter run by the **Typing Watcher** that suppresses pure English, pure Ukrainian, and code while letting Polish and **Code-Switched Polish** proceed to correction.
_Avoid_: Language detector, locale filter, classifier

**Code-Switched Polish**:
A Polish sentence containing one or more English or Ukrainian words used when the writer lacks the Polish term. It is treated as Polish and rewritten into natural neutral Polish.
_Avoid_: Mixed-language text, foreign input, hybrid sentence

**Correction Suggestion**:
A proposed neutral-Polish rewrite of the active text—including **Code-Switched Polish**—paired with a diff, a brief explanation, and a **Mistake Category**.
_Avoid_: Fix, autocomplete, grammar alert

**Floating Suggestion Card**:
The compact overlay anchored near the text cursor that shows a **Correction Suggestion** and lets the writer apply or dismiss it without leaving the active app.
_Avoid_: Popup, tooltip, popover, banner

**Mistake Category**:
The Polish error classification assigned to a **Correction Suggestion**: punctuation, spelling, inflection, syntax, style, or English/Ukrainian loanword.
_Avoid_: Error type, rule tag, violation kind

**Correction History**:
The local record of accepted **Correction Suggestions** and their **Mistake Categories**, used for progress stats and each **Weekly Coaching Report**.
_Avoid_: Edit log, suggestion archive, audit trail

**Weekly Coaching Report**:
A scheduled or on-demand Polish review generated from the last 7 days of **Correction History**, summarizing recurring **Mistake Categories** and concrete tips.
_Avoid_: Weekly summary, digest, progress report
