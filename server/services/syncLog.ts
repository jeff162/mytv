/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import crypto from "crypto";
import { db } from "../db";
import { recordSyncTombstone } from "./syncTombstones";

const SERVER_DEVICE_ID = "__server__";

export interface RecordServerSyncOperationInput {
  accountId: string;
  profileId: string;
  entityType: string;
  entityId: string | null;
  action: "create" | "update" | "delete";
  payload: Record<string, unknown> | null;
  createdAt?: string;
  tombstoneProfileId?: string;
  requestMethod?: string;
  requestUrl?: string;
}

export function recordServerSyncOperation(input: RecordServerSyncOperationInput): void {
  const createdAt = input.createdAt ?? new Date().toISOString();
  const appliedAt = new Date().toISOString();
  const operationId = crypto.randomUUID();
  db.prepare(
    `
    INSERT INTO sync_operations (
      operationId,
      accountId,
      profileId,
      deviceId,
      entityType,
      entityId,
      action,
      payload,
      createdAt,
      appliedAt,
      requestMethod,
      requestUrl
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    operationId,
    input.accountId,
    input.profileId,
    SERVER_DEVICE_ID,
    input.entityType,
    input.entityId,
    input.action,
    JSON.stringify(input.payload ?? null),
    createdAt,
    appliedAt,
    input.requestMethod ?? null,
    input.requestUrl ?? null,
  );

  if (input.action === "delete" && input.entityId) {
    recordSyncTombstone({
      accountId: input.accountId,
      profileId: input.tombstoneProfileId ?? input.profileId,
      entityType: input.entityType,
      entityId: input.entityId,
      deletedAt: createdAt,
      operationId,
    });
  }
}
