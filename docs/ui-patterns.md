# UI Patterns

This document records the UI patterns MyTV should follow to maintain visual and interaction consistency across the application.

## General Principles

- **Maintainability over Cleverness:** Favor simple, readable implementations over overly abstract solutions.
- **Compact Layouts:** Utilize mobile-first Tailwind design (`sm:`, `md:`). Avoid fixed `px` widths where possible; use responsive wrappers like `w-full max-w-lg`.

## Page Structure

- Due to the fixed bottom navigation, most main scrollable views MUST include bottom padding (e.g., `pb-24`) to ensure content isn't obscured.

## Modals & Overlays

- **Scroll Constraints:** To avoid double scrollbars and "hidden" buttons on smaller screens, modals should use `max-h-[85vh]` and `flex flex-col overflow-hidden` on the modal root. The inner content should be wrapped in a `flex-1 overflow-y-auto min-h-0` container.
- **Search Suggestions:** If an input has a dropdown that hides on blur (like TMDB search), attach `onMouseDown={(e) => e.preventDefault()}` to the dropdown container. This prevents the input's blur event from firing and hiding the suggestions before a click registers.

## Transience and Feedback

- Tag, status, and state indicators share uniform, subtle color treatments (e.g., `bg-green-100 text-green-700` for watching). Use these visual cues consistently across all UI elements.
- Always use `lucide-react` for iconography. Keep stroke widths and sizing consistent (typically size 16-20 for inline actions).
