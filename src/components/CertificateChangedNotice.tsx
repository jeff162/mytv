/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Settings' notice that the server's certificate changed (server/caddyRootChange.ts), shown until
// the user dismisses it. The desktop app's window shows the same text (electron/main.ts).

import React, { useState } from "react";
import { Loader2, QrCode, ShieldAlert } from "lucide-react";

import { api } from "../lib/api";
import { SHARED_MESSAGES } from "../lib/sharedMessages";
import { useToast } from "../lib/ToastContext";
import type { HttpsInfo, ServerCertificate } from "../lib/types";

export default function CertificateChangedNotice({
  certificate,
  onSetUpDevice,
  onAnswer,
}: {
  certificate: ServerCertificate;
  // Null when the server gives no address to set a device up from.
  onSetUpDevice: (() => void) | null;
  // The server's answer after acknowledging, or null to ask it again (the certificate changed again).
  onAnswer: (info: HttpsInfo | null) => void;
}) {
  const toast = useToast();
  const [saving, setSaving] = useState(false);

  const acknowledge = async () => {
    setSaving(true);
    try {
      onAnswer(await api.acknowledgeCertificate(certificate.sha256));
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Could not reach the server. Try again.");
      onAnswer(null);
    } finally {
      setSaving(false);
    }
  };

  return (
    <div
      role="alert"
      className="mb-8 rounded-2xl border border-amber-200 dark:border-amber-900 bg-amber-50 dark:bg-amber-950/40 p-4"
    >
      <div className="flex items-start gap-3">
        <div className="p-2 bg-amber-100 dark:bg-amber-900/60 text-amber-700 dark:text-amber-300 rounded-lg shrink-0">
          <ShieldAlert size={18} />
        </div>
        <div className="min-w-0 space-y-2 text-sm leading-relaxed text-amber-900 dark:text-amber-100">
          <p className="font-bold">{SHARED_MESSAGES.certificateChangedTitle}</p>
          <p>{SHARED_MESSAGES.certificateChangedBody}</p>
        </div>
      </div>
      <div className="mt-4 flex flex-col sm:flex-row gap-2">
        {onSetUpDevice && (
          <button
            onClick={onSetUpDevice}
            className="flex-1 flex items-center justify-center gap-2 px-4 py-3 rounded-2xl border border-amber-300 dark:border-amber-800 bg-white dark:bg-zinc-900 text-amber-900 dark:text-amber-100 font-bold hover:bg-amber-100 dark:hover:bg-zinc-800 transition-colors"
          >
            <QrCode size={16} />
            {SHARED_MESSAGES.deviceSetupTitle}
          </button>
        )}
        <button
          onClick={acknowledge}
          disabled={saving}
          className="flex-1 flex items-center justify-center gap-2 px-4 py-3 rounded-2xl bg-amber-600 text-white font-bold hover:bg-amber-700 transition-colors disabled:opacity-50"
        >
          {saving && <Loader2 className="animate-spin" size={16} />}
          {SHARED_MESSAGES.certificateChangedAcknowledge}
        </button>
      </div>
    </div>
  );
}
