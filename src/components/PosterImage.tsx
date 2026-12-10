/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import type { ReactNode } from "react";
import { readPosterUrl } from "../lib/posterUrl";

/**
 * A poster, or `fallback` when the address is missing or not one MyTV loads. Every poster goes
 * through here, because a stored address can come from a share code (src/lib/posterUrl.ts).
 */
export function PosterImage({
  url,
  alt = "",
  className,
  fallback = null,
}: {
  url: string | null | undefined;
  alt?: string;
  className?: string;
  fallback?: ReactNode;
}) {
  const src = readPosterUrl(url);
  if (!src) return <>{fallback}</>;
  return <img src={src} alt={alt} className={className} referrerPolicy="no-referrer" />;
}
