import type { Config } from "tailwindcss";

// Fitnest design tokens — shared with the Flutter app (mobile/lib/core/theme/tokens.dart).
export default {
  content: ["./app/**/*.{ts,tsx}", "./components/**/*.{ts,tsx}"],
  theme: {
    container: { center: true, padding: { DEFAULT: "1rem", md: "1.5rem" }, screens: { xl: "1200px" } },
    extend: {
      colors: {
        ink: "#101315",
        charcoal: { DEFAULT: "#15191C", 700: "#1E2327", 600: "#2A3035", 500: "#3A4147" },
        lime: { DEFAULT: "#C5F36A", 600: "#ADD94F", 50: "#F4FCE3" },
        paper: "#F5F6F4",
        muted: "#777F7A",
        line: "#E5E8E3",
        success: "#2F8A57",
        warning: "#B7791F",
        danger: "#C2413A",
      },
      fontFamily: {
        sans: ["var(--font-sans)", "system-ui", "sans-serif"],
        display: ["var(--font-display)", "var(--font-sans)", "system-ui", "sans-serif"],
      },
      borderRadius: { DEFAULT: "6px", md: "8px", lg: "10px" },
      boxShadow: { card: "0 1px 2px rgba(16,19,21,0.04), 0 1px 1px rgba(16,19,21,0.03)" },
    },
  },
  plugins: [],
} satisfies Config;
