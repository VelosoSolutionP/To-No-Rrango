"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import { API_BASE_URL, formatBRL, formatDateTime, problemDetail } from "@/lib/api";

interface Line { id: string; name: string; unit: string; quantity: number }

interface Page {
  storeName: string;
  supplierName: string;
  title: string;
  isOpen: boolean;
  deadline: string;
  status: "Invited" | "Negotiating" | "Final" | "Declined" | "Won" | "Lost";
  round: number;
  maxRounds: number;
  lines: Line[];
  offers: Array<{ lineId: string; unitPriceInCents: number }>;
  ask: { targets: Array<{ lineId: string; unitPriceInCents: number }>; message: string } | null;
  documentChecks: Array<{ lineId: string; verdict: "Confirmed" | "Differs" | "NotFound" | "Unreadable"; documentPriceInCents: number | null }>;
  orderText: string | null;
}

const cents = (value: string) => Math.round(Number(value.trim().replace(/\.(?=\d{3}(\D|$))/g, "").replace(",", ".")) * 100) || 0;
const typed = (value: number) => (value / 100).toFixed(2).replace(".", ",");
const amount = (value: number) => value.toLocaleString("pt-BR", { maximumFractionDigits: 3 });

export function SupplierQuoteClient({ token }: { token: string }) {
  const base = `${API_BASE_URL}/api/public/quotes/${encodeURIComponent(token)}`;
  const [page, setPage] = useState<Page | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [prices, setPrices] = useState<Record<string, string>>({});

  const call = useCallback(async (path: string, init?: RequestInit) => {
    const response = await fetch(`${base}${path}`, { cache: "no-store", ...init });

    if (!response.ok) {
      throw new Error(problemDetail(await response.json().catch(() => null)) ?? (response.status === 429 ? "Muitas tentativas. Aguarde um minuto." : "Não foi possível abrir a cotação."));
    }

    return (await response.json()) as Page;
  }, [base]);

  useEffect(() => {
    call("").then(setPage).catch((reason: Error) => setError(reason.message));
  }, [call]);

  async function send(path: string, init: RequestInit) {
    setBusy(true);
    setError(null);

    try {
      setPage(await call(path, init));
      setPrices({});
      window.scrollTo({ top: 0, behavior: "smooth" });
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : "Não foi possível enviar.");
    } finally {
      setBusy(false);
    }
  }

  const json = (body: unknown): RequestInit => ({ method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });

  function propose(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const values = new FormData(event.currentTarget);
    const number = (name: string) => {
      const value = String(values.get(name) ?? "").trim();
      return value === "" ? null : Number(value);
    };
    const file = values.get("file");
    const form = new FormData();
    form.append("proposal", JSON.stringify({
      prices: page!.lines.map((line) => ({ lineId: line.id, unitPriceInCents: cents(prices[line.id] ?? "") })).filter((price) => price.unitPriceInCents > 0),
      freightInCents: cents(String(values.get("freight") ?? "")),
      deliveryDays: number("deliveryDays"),
      paymentDays: number("paymentDays"),
      minimumOrderInCents: cents(String(values.get("minimum") ?? "")),
      notes: String(values.get("notes") ?? "") || null,
    }));
    if (file instanceof File) form.append("file", file);
    void send("/proposal", { method: "POST", body: form });
  }

  function answer(isFinal: boolean) {
    const list = Object.entries(prices).map(([lineId, value]) => ({ lineId, unitPriceInCents: cents(value) })).filter((price) => price.unitPriceInCents > 0);
    void send("/counter", json({ prices: list, isFinal }));
  }

  if (!page) {
    return (
      <main className="quote-page">
        <div className="card"><h2>{error ?? "Carregando cotação..."}</h2></div>
      </main>
    );
  }

  const offerOf = (id: string) => page.offers.find((offer) => offer.lineId === id)?.unitPriceInCents;
  const targetOf = (id: string) => page.ask?.targets.find((target) => target.lineId === id)?.unitPriceInCents;
  const doubts = page.documentChecks.filter((check) => check.verdict === "Differs" || check.verdict === "NotFound");

  return (
    <main className="quote-page">
      <header className="card">
        <p className="eyebrow">Cotação · {page.storeName}</p>
        <h1>{page.title}</h1>
        <p className="muted">{page.supplierName} · responder até {formatDateTime(page.deadline)}</p>
      </header>
      {error ? <p className="form-error">{error}</p> : null}

      {page.status === "Won" ? <div className="card"><h2>✅ Compra fechada com você</h2><pre>{page.orderText}</pre></div> : null}
      {page.status === "Lost" ? <div className="card"><h2>Cotação encerrada</h2><p>Desta vez a compra não ficou com você. Obrigado por participar.</p></div> : null}
      {page.status === "Declined" ? <div className="card"><h2>Resposta registrada</h2><p>Você informou que não vai cotar.</p></div> : null}
      {!page.isOpen && (page.status === "Invited" || page.status === "Negotiating" || page.status === "Final") ? <div className="card"><h2>O prazo desta cotação acabou</h2></div> : null}

      {page.isOpen && page.status === "Invited" ? (
        <form className="card quote-form" onSubmit={propose}>
          <h2>Seus preços</h2>
          {page.lines.map((line) => (
            <label className="quote-price" key={line.id}>
              <span>{amount(line.quantity)} {line.unit} · <b>{line.name}</b></span>
              <input inputMode="decimal" onChange={(event) => setPrices({ ...prices, [line.id]: event.target.value })} placeholder={`R$ por ${line.unit}`} value={prices[line.id] ?? ""} />
            </label>
          ))}
          <p className="muted">Deixe em branco o que você não vende.</p>
          <label>Frete (R$, 0 se for grátis)<input inputMode="decimal" name="freight" /></label>
          <label>Entrega em quantos dias<input inputMode="numeric" min={0} name="deliveryDays" type="number" /></label>
          <label>Prazo de pagamento em dias (0 = à vista)<input inputMode="numeric" min={0} name="paymentDays" type="number" /></label>
          <label>Pedido mínimo (R$)<input inputMode="decimal" name="minimum" /></label>
          <label>Condições especiais ou observação<textarea maxLength={500} name="notes" rows={3} /></label>
          <label>Anexe seu orçamento ou tabela de preços (obrigatório: PDF, Excel, CSV, XML ou foto, até 5 MB)
            <input accept=".pdf,.xlsx,.csv,.txt,.xml,.jpg,.jpeg,.png" name="file" required type="file" />
          </label>
          <button className="primary-button" disabled={busy} type="submit">{busy ? "Enviando..." : "Enviar proposta"}</button>
          <button className="secondary-button" disabled={busy} onClick={() => { if (window.confirm("Confirma que não vai cotar?")) void send("/decline", json({})); }} type="button">Não vou cotar</button>
        </form>
      ) : null}

      {doubts.length && page.status === "Negotiating" && page.round === 0 ? (
        <div className="card">
          <h3>Conferi seu documento</h3>
          <ul>
            {doubts.map((check) => {
              const line = page.lines.find((item) => item.id === check.lineId);
              return <li key={check.lineId}>{line?.name}: {check.verdict === "Differs" ? `no documento aparece ${formatBRL(check.documentPriceInCents ?? 0)}, diferente do preço informado.` : "não encontrei este item no documento."}</li>;
            })}
          </ul>
        </div>
      ) : null}

      {page.isOpen && page.status === "Negotiating" && page.ask ? (
        <div className="card quote-form">
          <h2>Contraproposta · rodada {page.round + 1} de {page.maxRounds}</h2>
          <p className="quote-ask">{page.ask.message}</p>
          {page.lines.filter((line) => offerOf(line.id)).map((line) => {
            const target = targetOf(line.id);
            return (
              <label className="quote-price" key={line.id}>
                <span>
                  {amount(line.quantity)} {line.unit} · <b>{line.name}</b>
                  <small>Seu preço: {formatBRL(offerOf(line.id)!)}{target ? ` · pedimos: ${formatBRL(target)}` : ""}</small>
                </span>
                <input inputMode="decimal" onChange={(event) => setPrices({ ...prices, [line.id]: event.target.value })} placeholder="Novo preço" value={prices[line.id] ?? ""} />
              </label>
            );
          })}
          <button className="primary-button" disabled={busy} onClick={() => void send("/counter", json({ prices: page.ask!.targets, isFinal: false }))} type="button">Aceitar os preços pedidos</button>
          <button className="secondary-button" disabled={busy || !Object.values(prices).some((value) => cents(value) > 0)} onClick={() => answer(false)} type="button">Enviar meu novo preço</button>
          <button className="secondary-button" disabled={busy} onClick={() => answer(true)} type="button">{Object.values(prices).some((value) => cents(value) > 0) ? "Enviar como preço final" : "Meu preço atual é o final"}</button>
          <button className="secondary-button" disabled={busy} onClick={() => setPrices(Object.fromEntries(page.ask!.targets.map((target) => [target.lineId, typed(target.unitPriceInCents)])))} type="button">Preencher com o pedido para ajustar</button>
        </div>
      ) : null}

      {page.isOpen && page.status === "Final" ? (
        <div className="card">
          <h2>Proposta registrada 👍</h2>
          <p>A loja vai comparar e avisar se fechar com você.</p>
          <ul>
            {page.lines.filter((line) => offerOf(line.id)).map((line) => <li key={line.id}>{line.name}: {formatBRL(offerOf(line.id)!)} por {line.unit}</li>)}
          </ul>
        </div>
      ) : null}
    </main>
  );
}
