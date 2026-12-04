"use client";

import { formatBRL, type AdminHttp } from "@/lib/admin-api";
import { useLoad } from "./shared";

interface MonthSavings {
  year: number;
  month: number;
  purchases: number;
  boughtInCents: number;
  savedInCents: number;
  percent: number;
}

const monthName = (item: MonthSavings) => new Date(item.year, item.month - 1, 1).toLocaleDateString("pt-BR", { month: "short", year: "2-digit" });
const percent = (value: number) => `${value.toLocaleString("pt-BR", { maximumFractionDigits: 1 })}%`;

/** What the negotiation saved in the month, from purchases actually closed. */
export function QuoteSavings({ establishmentId, http, onOpen }: { establishmentId: string; http: AdminHttp; onOpen?: () => void }) {
  const report = useLoad(() => http.get<MonthSavings[]>(`/establishments/${establishmentId}/quotations/savings`), [establishmentId]);

  if (!report.data?.length) return null;

  const [current, ...previous] = report.data;
  const biggest = Math.max(1, ...report.data.map((item) => item.savedInCents));
  const total = report.data.reduce((sum, item) => sum + item.savedInCents, 0);

  return (
    <article className="card quote-savings">
      <div className="quote-savings-head">
        <div>
          <p className="eyebrow">Economia nas compras este mês</p>
          <strong>{formatBRL(current.savedInCents)}</strong>
          <p className="muted">
            {current.purchases === 0
              ? "Nenhuma compra fechada por cotação neste mês ainda."
              : `${percent(current.percent)} abaixo das primeiras propostas, em ${current.purchases} compra(s) de ${formatBRL(current.boughtInCents)}.`}
          </p>
        </div>
        {onOpen ? <button className="secondary-button" onClick={onOpen} type="button">Fazer cotação</button> : null}
      </div>
      {total > 0 ? (
        <ul className="quote-savings-months">
          {[current, ...previous].map((item) => (
            <li key={`${item.year}-${item.month}`}>
              <span>{monthName(item)}</span>
              <i><b style={{ width: `${(item.savedInCents / biggest) * 100}%` }} /></i>
              <span>{formatBRL(item.savedInCents)}</span>
            </li>
          ))}
        </ul>
      ) : null}
      <p className="muted quote-savings-note">Conta só compra fechada: primeiro preço de cada fornecedor menos o preço comprado. Frete não entra na economia.</p>
    </article>
  );
}
