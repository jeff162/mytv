/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

export const parseImportBundle = (text: string) => {
  try {
    let payloadStr = text;
    // Normalize dashes as users might use different ones or OS might replace them
    const match = text.match(/[-—–]{5}BEGIN MYTV BUNDLE[-—–]{5}\s*([A-Za-z0-9+/=\s]+?)\s*[-—–]{5}END MYTV BUNDLE[-—–]{5}/);
    let parsed: any;
    if (match) {
      const base64 = match[1].replace(/\s+/g, '');
      payloadStr = decodeURIComponent(escape(atob(base64)));
      parsed = JSON.parse(payloadStr);
    } else {
      parsed = JSON.parse(text);
    }
    
    // Infer type for old recommendation bundles that lack the type field
    if (!parsed.type && parsed.v === 1 && parsed.senderId && parsed.iv && parsed.data && parsed.tag) {
      parsed.type = 'mytv-recommendations-file';
    }
    
    return parsed;
  } catch (e) {
    return null;
  }
};
