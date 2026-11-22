# Dispose entry state and bin selector — 21 November 2026

The customer bin selector uses an inline hint instead of a floating label.
The existing YOUR SMART BIN heading supplies the field context, and both the
placeholder and selected value sit vertically in the middle of the field.
The demo selector uses the same treatment. Alignment is checked at normal and
enlarged text sizes in narrow/light/dark layouts.

Previously, each disposal refresh restored the latest backend QR session into
the main QR card, including old completed sessions. Opening Dispose could show
Deposit recorded / Accepted and an old expiry even before choosing a new bin.

The controller still reads and retains the complete server snapshot in `session`
and `records`. A transient `currentSession` view now identifies the workflow for
the current visit. It resumes a valid active QR, an authorized deposit still
within its window, or a latest pending disposal, including one whose QR is
already closed. It does not restore accepted, rejected, reviewed or otherwise
finished historical sessions into the QR card. Starting a new QR explicitly
sets the current workflow. No QR is generated automatically on entry.

A result completed while the page is active remains visible as feedback for
that visit. Leaving and returning revalidates resumable state and returns a
finished workflow to the start prompt. Results completed while away also stay
in history rather than replacing the new-disposal prompt. Choosing a new bin
clears the finished presentation state. Records and sessions are never deleted,
rewritten or cancelled by this presentation reset.

No backend function, model attribute, permission or persistence contract changed.
Existing QR secrecy, expiry, mutation/retry, owner-change and pending-disposal
guards remain. Completed items stay in Disposal history and can still be opened.
Verification covers active/used session restoration, pending closed-session
restoration, terminal history, completion during/away from the visit, placeholder
and selected-value alignment, disposal actions, demo workflows and service-tab
navigation. No standalone preview or screenshot was generated in the repository.
