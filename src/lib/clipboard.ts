/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Copies text, resolving to whether it worked, so a caller shows "Copied"
// only when something was.
//
// The web app is usually opened over plain HTTP from another computer, where
// browsers leave `navigator.clipboard` undefined (it exists only on a secure
// page: HTTPS or localhost). The older `execCommand("copy")` on a selected
// text box still works there, so it is the fallback. Do not call
// `navigator.clipboard` directly: it works on the server's own machine and
// throws everywhere else.
export async function copyText(text: string): Promise<boolean> {
  if (navigator.clipboard?.writeText) {
    try {
      await navigator.clipboard.writeText(text);
      return true;
    } catch (e) {
      console.error("Failed to copy", e);
      return false;
    }
  }
  const textArea = document.createElement("textarea");
  textArea.value = text;
  // Fixed at the top so focusing it does not scroll the page.
  textArea.style.top = "0";
  textArea.style.left = "0";
  textArea.style.position = "fixed";
  document.body.appendChild(textArea);
  textArea.focus();
  textArea.select();
  try {
    return document.execCommand("copy");
  } catch (e) {
    console.error("Failed to copy via execCommand", e);
    return false;
  } finally {
    document.body.removeChild(textArea);
  }
}
