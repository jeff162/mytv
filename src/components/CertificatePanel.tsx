/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// How to install and trust the server's certificate on each kind of device. The same panel as
// Flutter's `CertificatePanelPage`, with its text from shared/certificate-panel.json. Opened from
// Settings, where MyTV is already in use, so it stops at trusting the certificate rather than going
// on to installing MyTV.

import React, { useState } from "react";
import { Check, ChevronLeft, Compass, Copy, Download } from "lucide-react";

import PageHeader from "./PageHeader";
import panel from "../../shared/certificate-panel.json";
import { fillMessage } from "../lib/sharedMessages";
import type { ServerCertificate } from "../lib/types";

// The steps shown first: this device's kind, from the browser. An iPad's Safari says it is a Mac,
// and only its touch screen tells them apart.
export function defaultCertificateDeviceId(
  userAgent = navigator.userAgent,
  maxTouchPoints = navigator.maxTouchPoints,
): string {
  if (/iPhone|iPad|iPod/.test(userAgent)) return "iphone";
  if (/Macintosh/.test(userAgent) && maxTouchPoints > 1) return "iphone";
  if (/Android/.test(userAgent)) return "android";
  if (/Windows/.test(userAgent)) return "windows";
  if (/Macintosh/.test(userAgent)) return "mac";
  return "linux";
}

// Opens an https address in Safari from another iPhone browser: iOS 17 and later hand an
// `x-safari-https://` link to Safari. Apple does not document it, so Copy address stays beside it;
// where it does nothing, nothing breaks.
export function safariLink(origin: string): string {
  return `x-safari-${origin}/`;
}

// Copies this server's address, for opening it in another browser (on an iPhone, Safari, the only one
// there that can install the certificate). The clipboard API is refused on some pages, such as one
// whose certificate the browser was told to accept, so a hidden field and the older copy command are
// the fallback. The address is shown beside the button as well, for copying by hand.
async function copyText(text: string): Promise<boolean> {
  try {
    await navigator.clipboard.writeText(text);
    return true;
  } catch {
    const field = document.createElement("textarea");
    field.value = text;
    field.setAttribute("readonly", "");
    field.style.position = "fixed";
    field.style.opacity = "0";
    document.body.appendChild(field);
    field.select();
    field.setSelectionRange(0, text.length);
    const copied = document.execCommand("copy");
    field.remove();
    return copied;
  }
}

export default function CertificatePanel({
  certificate,
  onClose,
}: {
  certificate: ServerCertificate;
  onClose: () => void;
}) {
  const [deviceId, setDeviceId] = useState(defaultCertificateDeviceId);
  const [copied, setCopied] = useState(false);
  const address = window.location.origin;
  const device = panel.devices.find((d) => d.id === deviceId) ?? panel.devices[0];
  const expires = new Date(certificate.expires).toLocaleDateString(undefined, {
    dateStyle: "medium",
  });
  const body = "text-sm leading-relaxed text-zinc-500 dark:text-zinc-400";
  const heading = "text-sm font-bold text-zinc-800 dark:text-zinc-200";

  return (
    <div className="fixed inset-0 z-[80] bg-zinc-50 dark:bg-zinc-950 flex flex-col">
      <PageHeader
        className="h-[64px] px-4 border-b border-zinc-100 dark:border-zinc-900 bg-white dark:bg-zinc-950 sticky top-0 z-40 mb-0 pt-3"
        hideProfile
        leftContent={
          <button
            onClick={onClose}
            aria-label="Back"
            className="p-2 -ml-2 text-zinc-500 hover:text-zinc-900 dark:hover:text-zinc-100 transition-colors mt-0.5"
          >
            <ChevronLeft size={24} />
          </button>
        }
        title={panel.title}
        subtitle={panel.subtitle}
      />

      <div className="flex-1 overflow-y-auto">
        <div className="max-w-lg mx-auto p-6 space-y-6">
          {certificate.changed && (
            <p
              role="note"
              className="text-sm leading-relaxed font-semibold rounded-2xl p-4 bg-amber-50 text-amber-800 border border-amber-200 dark:bg-amber-950/40 dark:text-amber-200 dark:border-amber-900"
            >
              {panel.changedNote}
            </p>
          )}
          <p className={body}>{panel.whatItIs}</p>
          <p className="text-sm leading-relaxed rounded-2xl p-4 bg-amber-50 text-amber-700 border border-amber-100 dark:bg-amber-950/40 dark:text-amber-300 dark:border-amber-900">
            {panel.whatTrustingMeans}
          </p>

          <a
            href="/api/https/caddy-root-certificate"
            download="root-certificate.crt"
            className="w-full flex items-center justify-center gap-3 bg-indigo-600 text-white py-4 rounded-2xl font-bold hover:bg-indigo-700 transition-colors"
          >
            <Download size={20} />
            {panel.download}
          </a>

          <div>
            <label className="block text-xs font-bold text-zinc-400 uppercase tracking-widest mb-2">
              {panel.deviceLabel}
              <select
                value={deviceId}
                onChange={(e) => setDeviceId(e.target.value)}
                className="mt-2 block w-full rounded-xl border border-zinc-200 dark:border-zinc-800 bg-white dark:bg-zinc-900 px-3 py-2.5 text-sm font-semibold normal-case tracking-normal text-zinc-800 dark:text-zinc-200"
              >
                {panel.devices.map((d) => (
                  <option key={d.id} value={d.id}>
                    {d.name}
                  </option>
                ))}
              </select>
            </label>
            <ol className="mt-4 space-y-2">
              {device.steps.map((step, i) => {
                // A step that is easy to miss (an iPhone's full trust) is boxed and bold.
                const standsOut = device.lastStepStandsOut && i === device.steps.length - 1;
                return (
                  <li
                    key={step}
                    className={
                      standsOut
                        ? "flex gap-2 rounded-xl p-3 bg-indigo-50 dark:bg-indigo-950 border border-indigo-100 dark:border-indigo-900 text-sm leading-relaxed font-bold text-indigo-700 dark:text-indigo-300"
                        : `flex gap-2 ${body}`
                    }
                  >
                    <span className="w-5 shrink-0 font-bold">{i + 1}.</span>
                    <span>
                      {step}
                      {i === 0 && device.firstStepCopiesAddress && (
                        <span className="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1">
                          <a
                            href={safariLink(address)}
                            className="inline-flex items-center gap-2 rounded-xl bg-indigo-600 px-3 py-2 text-sm font-semibold text-white hover:bg-indigo-700"
                          >
                            <Compass size={16} />
                            {panel.openInSafari}
                          </a>
                          <button
                            type="button"
                            onClick={async () => setCopied(await copyText(address))}
                            className="inline-flex items-center gap-2 rounded-xl border border-zinc-200 dark:border-zinc-800 bg-white dark:bg-zinc-900 px-3 py-2 text-sm font-semibold text-zinc-800 dark:text-zinc-200"
                          >
                            {copied ? <Check size={16} /> : <Copy size={16} />}
                            {copied ? panel.addressCopied : panel.copyAddress}
                          </button>
                          <span className="font-mono text-xs break-all select-all">{address}</span>
                        </span>
                      )}
                    </span>
                  </li>
                );
              })}
            </ol>
            {device.note && <p className={`mt-3 ${body}`}>{device.note}</p>}
          </div>

          <p className={body}>{panel.reopen}</p>

          <details>
            <summary className={`${heading} cursor-pointer`}>{panel.removingTitle}</summary>
            <p className={`mt-2 ${body}`}>{device.removing}</p>
            <p className={`mt-2 ${body}`}>
              {fillMessage(panel.listedAs, { name: certificate.name })}
            </p>
            <p className={`mt-2 ${body}`}>{panel.sameName}</p>
          </details>

          <section>
            <h3 className={heading}>{panel.fingerprintTitle}</h3>
            <p className={`mt-2 ${body}`}>{panel.fingerprintNote}</p>
            <p className="mt-3 text-xs text-zinc-400">{panel.fingerprintCaption}</p>
            <dl className="mt-1 space-y-2 text-xs">
              <div>
                <dt className="font-bold text-zinc-600 dark:text-zinc-300">SHA-256</dt>
                <dd className="font-mono break-all text-zinc-500 dark:text-zinc-400 select-all">
                  {certificate.sha256}
                </dd>
              </div>
              <div>
                <dt className="font-bold text-zinc-600 dark:text-zinc-300">SHA-1</dt>
                <dd className="font-mono break-all text-zinc-500 dark:text-zinc-400 select-all">
                  {certificate.sha1}
                </dd>
              </div>
            </dl>
            <p className="mt-1 text-xs text-zinc-400">{panel.sha1Note}</p>
            <p className="mt-3 text-xs text-zinc-400">
              {certificate.name}
              <br />
              {fillMessage(panel.expires, { date: expires })}
            </p>
          </section>
        </div>
      </div>
    </div>
  );
}
