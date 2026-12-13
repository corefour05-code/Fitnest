"use client";

import { useState } from "react";
import { Alert, Button, Field, Input, Textarea } from "@/components/ui";
import { api, ApiError } from "@/lib/api";

export function ContactForm() {
  const [form, setForm] = useState({ full_name: "", email: "", phone: "", gym_name: "", message: "" });
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [status, setStatus] = useState<"idle" | "sending" | "sent" | "error">("idle");
  const [message, setMessage] = useState("");

  const set = (k: keyof typeof form) => (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement>) => setForm({ ...form, [k]: e.target.value });

  function validate() {
    const e: Record<string, string> = {};
    if (!form.full_name.trim()) e.full_name = "Enter your name";
    if (!/^\S+@\S+\.\S+$/.test(form.email)) e.email = "Enter a valid email address";
    if (form.message.trim().length < 10) e.message = "Please write at least 10 characters";
    setErrors(e);
    return Object.keys(e).length === 0;
  }

  async function submit(ev: React.FormEvent) {
    ev.preventDefault();
    if (!validate()) return;
    setStatus("sending");
    try {
      const body = { ...form, phone: form.phone || null, gym_name: form.gym_name || null };
      const res = await api<{ message: string }>("/public/contact", { method: "POST", json: body, auth: false });
      setMessage(res.message);
      setStatus("sent");
    } catch (err) {
      const e = err as ApiError;
      setErrors(e.fields ?? {});
      setMessage(e.message);
      setStatus("error");
    }
  }

  if (status === "sent") return <Alert tone="success">{message}</Alert>;

  return (
    <form onSubmit={submit} noValidate className="space-y-4">
      {status === "error" && <Alert tone="error">{message}</Alert>}
      <div className="grid gap-4 sm:grid-cols-2">
        <Field label="Full name" htmlFor="full_name" error={errors.full_name}>
          <Input id="full_name" value={form.full_name} onChange={set("full_name")} invalid={!!errors.full_name} autoComplete="name" />
        </Field>
        <Field label="Email" htmlFor="email" error={errors.email}>
          <Input id="email" type="email" value={form.email} onChange={set("email")} invalid={!!errors.email} autoComplete="email" />
        </Field>
        <Field label="Phone (optional)" htmlFor="phone" error={errors.phone}>
          <Input id="phone" value={form.phone} onChange={set("phone")} invalid={!!errors.phone} autoComplete="tel" />
        </Field>
        <Field label="Gym name (optional)" htmlFor="gym_name">
          <Input id="gym_name" value={form.gym_name} onChange={set("gym_name")} autoComplete="organization" />
        </Field>
      </div>
      <Field label="How can we help?" htmlFor="message" error={errors.message}>
        <Textarea id="message" rows={5} value={form.message} onChange={set("message")} invalid={!!errors.message} />
      </Field>
      <Button type="submit" variant="dark" loading={status === "sending"}>Send message</Button>
    </form>
  );
}
