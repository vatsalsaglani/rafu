import { X } from "lucide-react";
import { AnimatePresence, motion } from "motion/react";
import { useEffect } from "react";
import { GITHUB_RELEASES_URL, LATEST_RELEASE } from "../lib/site";

/**
 * Shown as the releases page opens in a new tab: the three steps from the
 * disk image to first launch.
 */
export function InstallDialog({ open, onClose }: { open: boolean; onClose: () => void }) {
  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && onClose();
    document.addEventListener("keydown", onKey);
    document.documentElement.style.overflow = "hidden";
    return () => {
      document.removeEventListener("keydown", onKey);
      document.documentElement.style.overflow = "";
    };
  }, [open, onClose]);

  return (
    <AnimatePresence>
      {open ? (
        <motion.div
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          exit={{ opacity: 0 }}
          transition={{ duration: 0.18 }}
          className="fixed inset-0 z-[60] flex items-end justify-center bg-black/45 p-4 backdrop-blur-sm sm:items-center"
          onClick={onClose}
        >
          <motion.div
            role="dialog"
            aria-modal="true"
            aria-labelledby="install-title"
            initial={{ opacity: 0, y: 16, scale: 0.98 }}
            animate={{ opacity: 1, y: 0, scale: 1 }}
            exit={{ opacity: 0, y: 10, scale: 0.98 }}
            transition={{ type: "spring", bounce: 0, duration: 0.35 }}
            className="w-full max-w-md rounded-2xl border border-border-strong bg-elevated p-6 shadow-2xl"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="flex items-start justify-between gap-4">
              <div>
                <h2 id="install-title" className="text-lg font-semibold tracking-[-0.01em] text-text">
                  Install Rafu
                </h2>
                <p className="mt-1 text-[13px] leading-relaxed text-text-3">
                  The releases page just opened in a new tab.
                </p>
              </div>
              <button
                type="button"
                onClick={onClose}
                autoFocus
                aria-label="Close"
                className="inline-flex h-8 w-8 shrink-0 items-center justify-center rounded-lg border border-border bg-surface text-text-2 transition-colors hover:text-text"
              >
                <X size={14} />
              </button>
            </div>

            <ol className="mt-5 flex flex-col gap-4 text-[13.5px] leading-[1.6] text-text-2">
              <li className="flex gap-3">
                <StepN n={1} />
                <span>
                  Download <code className="font-mono text-[0.85em] text-text">{LATEST_RELEASE.asset}</code> from the{" "}
                  <a
                    href={GITHUB_RELEASES_URL}
                    target="_blank"
                    rel="noopener noreferrer"
                    className="font-medium text-accent underline decoration-accent/40 underline-offset-2 hover:decoration-accent"
                  >
                    latest release
                  </a>{" "}
                  <span className="text-text-3">({LATEST_RELEASE.version})</span>.
                </span>
              </li>
              <li className="flex gap-3">
                <StepN n={2} />
                <span>
                  Open it and drag <code className="font-mono text-[0.85em] text-text">Rafu.app</code> to{" "}
                  <code className="font-mono text-[0.85em] text-text">Applications</code>.
                </span>
              </li>
              <li className="flex gap-3">
                <StepN n={3} />
                <span>Open Rafu from Applications — and mend.</span>
              </li>
            </ol>

            <p className="mt-5 border-t border-border pt-4 text-[11.5px] leading-relaxed text-text-3">
              Drag Rafu from the disk image straight to Applications. If your Downloads folder syncs with Google
              Drive, Dropbox, iCloud or OneDrive, do not copy the app into it: macOS can then say that the app is
              damaged.
            </p>
          </motion.div>
        </motion.div>
      ) : null}
    </AnimatePresence>
  );
}

function StepN({ n }: { n: number }) {
  return (
    <span
      aria-hidden="true"
      className="mt-px flex h-5 w-5 shrink-0 items-center justify-center rounded-full font-mono text-[11px]"
      style={{ background: "color-mix(in srgb, var(--accent) 16%, transparent)", color: "var(--accent)" }}
    >
      {n}
    </span>
  );
}
