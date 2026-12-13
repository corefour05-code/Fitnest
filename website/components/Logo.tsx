import { config } from "@/lib/config";

/** Wordmark: a lime "nest" mark (three stacked bars, like loaded plates) + product name. */
export function Logo({ tone = "dark", className = "" }: { tone?: "dark" | "light"; className?: string }) {
  return (
    <span className={`inline-flex items-center gap-2 ${className}`}>
      <svg width="26" height="26" viewBox="0 0 26 26" aria-hidden>
        <rect width="26" height="26" rx="6" fill={tone === "dark" ? "#101315" : "#C5F36A"} />
        <rect x="6" y="7" width="14" height="3" rx="1" fill={tone === "dark" ? "#C5F36A" : "#101315"} />
        <rect x="6" y="11.5" width="10" height="3" rx="1" fill={tone === "dark" ? "#C5F36A" : "#101315"} />
        <rect x="6" y="16" width="6" height="3" rx="1" fill={tone === "dark" ? "#C5F36A" : "#101315"} />
      </svg>
      <span className={`font-display text-[17px] font-semibold tracking-tight ${tone === "dark" ? "text-ink" : "text-white"}`}>
        {config.appName}
      </span>
    </span>
  );
}
