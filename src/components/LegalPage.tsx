import { getContext } from "@/lib/session";
import { legal } from "@/lib/legal";

export default async function LegalPage({ doc }: { doc: "terms" | "privacy" }) {
  const { lang } = await getContext();
  const l = legal[lang];
  const d = l[doc];
  return (
    <article className="card space-y-4 leading-relaxed">
      <div className="note mb-0">{l.draft}</div>
      <header>
        <h1 className="h1 mb-1">{d.title}</h1>
        <p className="text-sm text-stone-500">
          {lang === "ru" ? "Обновлено" : "עודכן"}: {d.updated}
        </p>
      </header>
      <p>{d.intro}</p>
      {d.sections.map((s) => (
        <section key={s.h} className="space-y-2">
          <h2 className="text-lg font-semibold">{s.h}</h2>
          {s.p.map((p) => (
            <p key={p}>{p}</p>
          ))}
        </section>
      ))}
    </article>
  );
}
