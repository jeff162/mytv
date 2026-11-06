/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useState, useEffect, useRef } from "react";
import { motion, AnimatePresence, useMotionValue, useSpring } from "motion/react";
import { RefreshCw } from "lucide-react";

interface PullToRefreshProps {
  onRefresh: () => Promise<void>;
  children: React.ReactNode;
  disabled?: boolean;
  onSwipeLeft?: () => void;
  onSwipeRight?: () => void;
  // When this value changes, the scroll container is reset to the
  // top. The PullToRefresh wrapper owns the actual scrollable
  // element (`overflow-y-auto`), so a `window.scrollTo` from the
  // parent doesn't work — the document body itself never scrolls.
  scrollResetKey?: string | number;
}

export default function PullToRefresh({
  onRefresh,
  children,
  disabled = false,
  onSwipeLeft,
  onSwipeRight,
  scrollResetKey,
}: PullToRefreshProps) {
  const [startY, setStartY] = useState<number | null>(null);
  const [startX, setStartX] = useState<number | null>(null);
  const [currentX, setCurrentX] = useState<number | null>(null);
  const [currentY, setCurrentY] = useState<number | null>(null);
  const [pulling, setPulling] = useState(false);
  const [refreshing, setRefreshing] = useState(false);
  const [isAtTop, setIsAtTop] = useState(true);

  const y = useMotionValue(0);
  const springY = useSpring(y, { damping: 25, stiffness: 200 });

  const containerRef = useRef<HTMLDivElement>(null);
  const threshold = 100;
  const maxPull = 150;

  useEffect(() => {
    const handleScroll = () => {
      if (containerRef.current) {
        setIsAtTop(containerRef.current.scrollTop === 0);
      }
    };

    const container = containerRef.current;
    if (container) {
      container.addEventListener("scroll", handleScroll, { passive: true });
      return () => container.removeEventListener("scroll", handleScroll);
    }
  }, []);

  useEffect(() => {
    if (containerRef.current) {
      containerRef.current.scrollTop = 0;
    }
  }, [scrollResetKey]);

  // React Portals (Modals like AddShow / SourceManager / DataManager
  // are mounted to document.body) bubble synthetic events back up
  // the React tree even though they're DOM-isolated. Without this
  // guard, a touch inside a portal'd modal would trigger pull-to-
  // refresh out here — and the resulting refreshKey bump would
  // re-mount the parent screen and dismiss the modal. Ignore any
  // gesture whose target isn't an actual DOM descendant of our
  // scrollable container.
  const isOurTouch = (target: EventTarget | null) =>
    target instanceof Node && containerRef.current?.contains(target) === true;

  const handleTouchStart = (e: React.TouchEvent) => {
    if (refreshing) return;
    if (!isOurTouch(e.target)) return;
    setStartY(e.touches[0].pageY);
    setStartX(e.touches[0].pageX);
    setCurrentX(e.touches[0].pageX);
    setCurrentY(e.touches[0].pageY);
  };

  const handleTouchMove = (e: React.TouchEvent) => {
    if (refreshing || startY === null || startX === null) return;

    const pageY = e.touches[0].pageY;
    const pageX = e.touches[0].pageX;
    setCurrentX(pageX);
    setCurrentY(pageY);

    const diffY = pageY - startY;
    const diffX = pageX - startX;

    // Only engage pull-to-refresh if dragging mainly downwards and we are at the top and not disabled
    if (!disabled && Math.abs(diffY) > Math.abs(diffX) && diffY > 10 && isAtTop) {
      if (!pulling) setPulling(true);
      y.set(Math.min((diffY - 10) * 0.4, maxPull));
    } else {
      if (pulling) setPulling(false);
      y.set(0);
    }
  };

  const handleTouchEnd = async () => {
    if (startX !== null && currentX !== null && startY !== null && currentY !== null) {
      const diffX = startX - currentX; // positive if swiped left
      const diffY = startY - currentY; // positive if swiped up

      // Horizontal swipe detected
      if (Math.abs(diffX) > Math.abs(diffY) && Math.abs(diffX) > 50) {
        if (diffX > 0 && onSwipeLeft) {
          onSwipeLeft();
        } else if (diffX < 0 && onSwipeRight) {
          onSwipeRight();
        }
      }
    }

    setStartY(null);
    setStartX(null);
    setCurrentX(null);
    setCurrentY(null);
    if (!pulling || refreshing) return;

    const currentPulledY = y.get();

    if (currentPulledY >= threshold) {
      setRefreshing(true);
      y.set(60);

      try {
        await onRefresh();
      } finally {
        setTimeout(() => {
          setRefreshing(false);
          y.set(0);
          setPulling(false);
        }, 500);
      }
    } else {
      y.set(0);
      setPulling(false);
    }
  };

  return (
    <div
      ref={containerRef}
      className="relative h-full overflow-y-auto overflow-x-hidden touch-pan-y"
      onTouchStart={handleTouchStart}
      onTouchMove={handleTouchMove}
      onTouchEnd={handleTouchEnd}
    >
      <motion.div
        className="absolute top-0 left-0 right-0 flex justify-center z-50 pointer-events-none"
        style={{ height: springY }}
      >
        <AnimatePresence>
          {(pulling || refreshing) && (
            <motion.div
              initial={{ opacity: 0, scale: 0.5, y: -20 }}
              animate={{
                opacity: 1,
                scale: 1,
                y: 0,
                rotate: refreshing ? 360 : y.get() * 2,
              }}
              exit={{ opacity: 0, scale: 0.5, y: -20 }}
              transition={
                refreshing
                  ? {
                      rotate: { duration: 1, repeat: Infinity, ease: "linear" },
                      opacity: { duration: 0.2 },
                    }
                  : { duration: 0.1 }
              }
              className="mt-4 bg-white dark:bg-zinc-800 p-2 rounded-full shadow-lg border border-zinc-100 dark:border-zinc-700 text-indigo-600"
            >
              <RefreshCw size={20} />
            </motion.div>
          )}
        </AnimatePresence>
      </motion.div>

      <motion.div style={{ y: springY }} className="min-h-full">
        {children}
      </motion.div>
    </div>
  );
}
