/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The QR code for the Flutter build's HTTPS address, which another device scans to open MyTV and
// install it. The same panel as Flutter's `DeviceSetupDialog`, with its text from
// shared/messages.json. Opened from Settings.

import React from "react";
import { motion } from "motion/react";
import { QrCode } from "lucide-react";

import { qrCodePath } from "../../shared/qrCode";
import { SHARED_MESSAGES } from "../lib/sharedMessages";

export default function DeviceSetupPanel({
  address,
  serverName,
  serverBuild,
  hasCertificate,
  onClose,
}: {
  address: string;
  // Which server the code is for, so a household with more than one can tell, and which MyTV it
  // runs. Either is left out when not known.
  serverName: string | null;
  serverBuild: string | null;
  // Whether the server's Caddy has a certificate to install, and so whether the device's browser
  // will warn about the address.
  hasCertificate: boolean;
  onClose: () => void;
}) {
  const { size, d } = qrCodePath(address);
  const body = "text-sm leading-relaxed text-zinc-500 dark:text-zinc-400";

  return (
    <motion.div
      initial={{ opacity: 0 }}
      animate={{ opacity: 1 }}
      exit={{ opacity: 0 }}
      onClick={onClose}
      className="fixed inset-0 z-[90] bg-black/40 backdrop-blur-sm flex items-center justify-center px-6"
    >
      <motion.div
        initial={{ y: 20, opacity: 0 }}
        animate={{ y: 0, opacity: 1 }}
        exit={{ y: 20, opacity: 0 }}
        onClick={(e) => e.stopPropagation()}
        role="dialog"
        aria-modal="true"
        aria-labelledby="device-setup-title"
        className="w-full max-w-sm max-h-[85vh] flex flex-col overflow-hidden rounded-3xl bg-white dark:bg-zinc-950 border border-zinc-200 dark:border-zinc-800 shadow-2xl"
      >
        <div className="flex-1 overflow-y-auto min-h-0 p-6 text-center">
          <div className="w-12 h-12 mx-auto mb-4 bg-indigo-50 dark:bg-indigo-950 text-indigo-600 rounded-2xl flex items-center justify-center">
            <QrCode size={22} />
          </div>
          <h3
            id="device-setup-title"
            className="text-lg font-black text-zinc-900 dark:text-zinc-100 tracking-tight"
          >
            {SHARED_MESSAGES.deviceSetupTitle}
          </h3>
          <p className={`mt-3 ${body}`}>{SHARED_MESSAGES.deviceSetupScan}</p>
          {/* Dark on white in both themes, as readers expect, with the quiet zone drawn in. */}
          <svg
            viewBox={`0 0 ${size} ${size}`}
            shapeRendering="crispEdges"
            role="img"
            aria-label={address}
            className="mt-4 mx-auto w-60 h-60 rounded-xl"
          >
            <rect width={size} height={size} fill="#fff" />
            <path d={d} fill="#000" />
          </svg>
          {hasCertificate && <p className={`mt-4 ${body}`}>{SHARED_MESSAGES.deviceSetupWarning}</p>}
          <p className={`mt-4 ${body}`}>{SHARED_MESSAGES.deviceSetupAddress}</p>
          <p className="mt-1 text-sm font-mono font-bold text-zinc-800 dark:text-zinc-200 break-all select-all">
            {address}
          </p>
          {serverName && (
            <p className="mt-3 text-sm font-semibold text-zinc-700 dark:text-zinc-300">
              {serverName}
            </p>
          )}
          {serverBuild && (
            <p className="mt-0.5 text-xs text-zinc-400 dark:text-zinc-500">{serverBuild}</p>
          )}
          <button
            onClick={onClose}
            className="block mx-auto mt-6 text-[10px] font-black text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 uppercase tracking-widest"
          >
            Close
          </button>
        </div>
      </motion.div>
    </motion.div>
  );
}
