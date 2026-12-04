"use client";

import { useEffect, useState } from "react";
import { API_BASE_URL, problemDetail } from "@/lib/api";

interface Page {
  storeName: string;
  accountantName: string;
  months: Array<{ year: number; month: number }>;
}

/** The accountant's page, opened by the store's link. No login: only the sales and purchases of closed months. */
export function AccountingDownloads({ token }: { token: string }) {
  const base = `${API_BASE_URL}/api/public/accounting/${encodeURIComponent(token)}`;
  const [page, setPage] = useState<Page | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    async function load() {
      const response = await fetch(base, { cache: "no-store" });

      if (!response.ok) {
        throw new Error(problemDetail(await response.json().catch(() => null)) ?? "Não foi possível abrir esta página.");
      }

      setPage((await response.json()) as Page);
    }

    load().catch((reason: Error) => setError(reason.message));
  }, [base]);

  if (!page) {
    return (
      <main className="quote-page">
        <div className="card"><h2>{error ?? "Abrindo..."}</h2></div>
      </main>
    );
  }

  return (
    <main className="quote-page">
      <header className="card">
        <p className="eyebrow">Fechamento do mês</p>
        <h1>{page.storeName}</h1>
        <p className="muted">Olá, {page.accountantName}. Escolha o mês para baixar.</p>
      </header>
      <ul className="card accounting-months">
        {page.months.map((item) => (
          <li key={`${item.year}-${item.month}`}>
            <span>{new Date(item.year, item.month - 1, 1).toLocaleDateString("pt-BR", { month: "long", year: "numeric" })}</span>
            <a className="secondary-button" href={`${base}/${item.year}/${item.month}`}>Baixar</a>
          </li>
        ))}
      </ul>
      <p className="muted">O arquivo traz vendas, vendas por dia, formas de pagamento e compras registradas no sistema, para conferência. Não é documento fiscal nem guia.</p>
    </main>
  );
}
