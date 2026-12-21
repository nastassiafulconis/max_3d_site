import { useLanguage } from "@/contexts/LanguageContext";
import { useState } from "react";

type Status = "idle" | "sending" | "sent" | "error";

const labelClass = "block mb-2 text-sm uppercase tracking-wider font-bold";
const fieldClass = "site-field w-full border-0 border-b py-2 text-lg";

export const ContactForm = () => {
  const { t } = useLanguage();
  const [status, setStatus] = useState<Status>("idle");

  const handleSubmit = async (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const form = e.currentTarget;
    const formData = new FormData(form);
    setStatus("sending");

    try {
      const response = await fetch("/api/contact", {
        method: "POST",
        body: JSON.stringify({
          name: formData.get("name"),
          email: formData.get("email"),
          message: formData.get("message"),
        }),
        headers: {
          "Content-Type": "application/json",
        },
      });

      if (response.ok) {
        form.reset();
        setStatus("sent");
      } else {
        setStatus("error");
      }
    } catch (error) {
      console.log("An error occurred. Please try again later.", error);
      setStatus("error");
    }
  };

  return (
    <form onSubmit={handleSubmit} className="w-full max-w-2xl space-y-10 px-4 py-8">
      <div className="grid gap-10 md:grid-cols-2">
        <div>
          <label htmlFor="name" className={labelClass}>
            {t("contact.name")}
          </label>
          <input type="text" id="name" name="name" autoComplete="name" required maxLength={200} className={fieldClass} />
        </div>

        <div>
          <label htmlFor="email" className={labelClass}>
            {t("contact.email")}
          </label>
          <input type="email" id="email" name="email" autoComplete="email" required maxLength={254} className={fieldClass} />
        </div>
      </div>

      <div>
        <label htmlFor="message" className={labelClass}>
          {t("contact.message")}
        </label>
        <textarea id="message" name="message" required rows={6} maxLength={10000} className={`${fieldClass} resize-y`} />
      </div>

      <div className="flex flex-col items-start gap-6 md:flex-row md:items-center">
        <button type="submit" disabled={status === "sending"} className="site-button">
          {status === "sending" ? t("contact.sending") : t("contact.send")}
        </button>

        <p role="status" aria-live="polite" className="text-lg">
          {status === "sent" && `✓ ${t("contact.success")}`}
          {status === "error" && `✕ ${t("contact.error")}`}
        </p>
      </div>
    </form>
  );
};
