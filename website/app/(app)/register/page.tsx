import type { Metadata } from "next";
import { Suspense } from "react";
import { RegisterWizard } from "./RegisterWizard";
import { Spinner } from "@/components/ui";

export const metadata: Metadata = { title: "Register your gym" };

export default function RegisterPage() {
  return (
    <Suspense fallback={<Spinner />}>
      <RegisterWizard />
    </Suspense>
  );
}
