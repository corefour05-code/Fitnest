import { LinkButton } from "@/components/ui";

export default function NotFound() {
  return (
    <main className="flex min-h-screen flex-col items-center justify-center gap-4 px-4 text-center">
      <p className="eyebrow">404</p>
      <h1 className="h-display text-3xl">Page not found</h1>
      <p className="text-muted">The page you are looking for doesn&apos;t exist or has moved.</p>
      <LinkButton href="/" variant="dark">Back to home</LinkButton>
    </main>
  );
}
