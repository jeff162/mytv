/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import crypto from "crypto";
import type { Request, Response } from "express";

const DEVICE_JOIN_PASSWORD_ENV = "MYTV_DEVICE_JOIN_PASSWORD";

export function isDeviceJoinPasswordRequired(): boolean {
  return getDeviceJoinPassword() !== null;
}

export function hasValidDeviceJoinPassword(req: Request): boolean {
  const expected = getDeviceJoinPassword();
  if (!expected) return true;

  const provided = getProvidedDeviceJoinPassword(req);
  if (!provided) return false;

  const expectedBuffer = Buffer.from(expected);
  const providedBuffer = Buffer.from(provided);
  return (
    expectedBuffer.length === providedBuffer.length &&
    crypto.timingSafeEqual(expectedBuffer, providedBuffer)
  );
}

export function requireDeviceJoinPassword(req: Request, res: Response): boolean {
  if (hasValidDeviceJoinPassword(req)) return true;

  res.status(403).json({
    error:
      "Device join password is required. Set x-device-join-password or deviceJoinPassword to connect this device.",
  });
  return false;
}

function getDeviceJoinPassword(): string | null {
  const value = process.env[DEVICE_JOIN_PASSWORD_ENV]?.trim();
  return value ? value : null;
}

function getProvidedDeviceJoinPassword(req: Request): string | null {
  const headerValue = req.headers["x-device-join-password"];
  if (typeof headerValue === "string" && headerValue.length > 0) return headerValue;

  const body = req.body as Record<string, unknown> | undefined;
  const bodyPassword = body?.deviceJoinPassword;
  if (typeof bodyPassword === "string" && bodyPassword.length > 0) return bodyPassword;

  const legacyJoinCode = body?.joinCode;
  if (typeof legacyJoinCode === "string" && legacyJoinCode.length > 0) return legacyJoinCode;

  return null;
}
