# Refine Reed

Local proofreading, correction history, and weekly writing coaching for Polish and English text input. It checks the active field after a typing pause and turns accepted fixes into progress feedback.

## Language

**Typing Watcher**:
An always-on background observer that checks the active text field after a short typing pause, without requiring a manual on/off toggle.
_Avoid_: Keylogger, listener, toggleable checker

**App Exclusion List**:
The set of applications and sensitive fields—such as terminals, code editors, and password inputs—where the **Typing Watcher** stays silent.
_Avoid_: Blocklist, ignore list, denylist

**Language Gate**:
The local filter run by the **Typing Watcher** that routes Polish and English excerpts to proofreading while suppressing pure Ukrainian, code, short fragments, and languages disabled by the **Proofreading Language Mode**.
_Avoid_: Language detector, locale filter, classifier

**Proofreading Language Mode**:
The user setting that controls which languages the **Language Gate** lets through: Auto checks Polish and English, Polish only suppresses English, and English only suppresses Polish.
_Avoid_: Target language, locale setting

**Correction Suggestion**:
A proposed grammar, spelling, punctuation, or clarity fix for Polish or English text, paired with a diff, a brief explanation in English, and a **Mistake Category**; foreign names and words stay intact.
_Avoid_: Fix, autocomplete, grammar alert, translation

**Floating Suggestion Card**:
The compact overlay anchored near the affected words or text cursor that shows a **Correction Suggestion** on underline hover or `⌥C` (bound only while a suggestion is ready) and lets the writer apply or dismiss it without leaving the active app.
_Avoid_: Popup, tooltip, popover, banner

**Mistake Category**:
The classification assigned to a **Correction Suggestion**: punctuation, spelling, inflection (shown as Grammar for English), syntax, or style. Legacy histories may still contain the retired English/Ukrainian loanword category.
_Avoid_: Error type, rule tag, violation kind

**Correction History**:
The local SQLite record of accepted **Correction Suggestions**, their **Proofreading Language**, and their **Mistake Categories**, used for progress stats and each **Weekly Coaching Report**.
_Avoid_: Edit log, suggestion archive, audit trail

**Weekly Coaching Report**:
A scheduled or on-demand review generated from the last 7 days of **Correction History**, summarizing recurring **Mistake Categories** and concrete tips, optionally filtered to Polish or English.
_Avoid_: Weekly summary, digest, progress report
