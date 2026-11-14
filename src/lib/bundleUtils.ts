/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

export const parseImportBundle = (text: string) => {
  try {
    let payloadStr = text;
    // Normalize dashes as users might use different ones or OS might replace them
    const match = text.match(
      /[-—–]{5}BEGIN MYTV BUNDLE[-—–]{5}\s*([A-Za-z0-9+/=\s]+?)\s*[-—–]{5}END MYTV BUNDLE[-—–]{5}/,
    );
    let parsed: any;
    if (match) {
      const base64 = match[1].replace(/\s+/g, "");
      payloadStr = decodeURIComponent(escape(atob(base64)));
      parsed = JSON.parse(payloadStr);
    } else {
      parsed = JSON.parse(text);
    }

    // Infer type for old recommendation bundles that lack the type field
    if (
      !parsed.type &&
      parsed.v === 1 &&
      parsed.senderId &&
      parsed.iv &&
      parsed.data &&
      parsed.tag
    ) {
      parsed.type = "mytv-recommendations-file";
    }

    return parsed;
  } catch (e) {
    return null;
  }
};

/**
 * The counts in an import preview, as phrases ("2 new", "1 sent before",
 * "1 duplicate"), leaving out the empty ones. Re-sent shows are imported
 * again; duplicates are skipped.
 */
export const importPreviewParts = (preview: {
  newCount?: number;
  receivedBeforeCount?: number;
  duplicateCount?: number;
}): string[] => {
  const parts: string[] = [];
  if ((preview.newCount ?? 0) > 0) parts.push(`${preview.newCount} new`);
  if ((preview.receivedBeforeCount ?? 0) > 0)
    parts.push(`${preview.receivedBeforeCount} sent before`);
  if ((preview.duplicateCount ?? 0) > 0) parts.push(`${preview.duplicateCount} duplicate`);
  return parts;
};

/** Joins phrases as "a", "a and b", or "a, b and c". */
export const joinPhrases = (parts: string[]): string =>
  parts.length <= 1
    ? (parts[0] ?? "")
    : `${parts.slice(0, -1).join(", ")} and ${parts[parts.length - 1]}`;
