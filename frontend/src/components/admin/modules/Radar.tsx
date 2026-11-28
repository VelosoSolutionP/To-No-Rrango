"use client";

import { useCallback, useEffect, useRef, useState, type FormEvent } from "react";
import { formatDateTime, type AdminHttp } from "@/lib/admin-api";
import { confirmDialog } from "../Dialog";
import { Empty, ErrorMessage, ModuleHeading, SubTabs, useLoad } from "./shared";

type MarketKind = "Online" | "Flyer" | "Receipt";

interface Alert {
  id: string;
  product: string;
  ean: string;
  market: string;
  city: string;
  price: number;
  referencePrice: number;
  savingPerUnit: number;
  savingPerPack: number;
  createdAt: string;
  acknowledged: boolean;
  sent: number;
  pending: number;
  failed: number;
}

interface Row {
  productId: string;
  product: string;
  ean: string;
  marketId: string;
  market: string;
  city: string;
  price: number;
  referencePrice: number;
  savingPerUnit: number;
  savingPerPack: number;
  isCheaper: boolean;
  collectedAt: string;
}

interface Product { id: string; name: string; ean: string; referencePrice: number; unitsPerPack: number; isActive: boolean }

interface Market {
  id: string;
  name: string;
  city: string;
  kind: MarketKind;
  collectUrlTemplate: string | null;
  pricePath: string | null;
  anchorPostalCode: string | null;
  flyerUrl: string | null;
  isActive: boolean;
  paused: boolean;
  pausedUntil: string | null;
  lastProblem: string | null;
  lastCollectedAt: string | null;
}

interface Overview {
  alerts: Alert[];
  comparison: Row[];
  products: Product[];
  markets: Market[];
  unacknowledgedCount: number;
  dispatchConfigured: boolean;
}

const cities = ["Belo Horizonte", "Contagem", "Betim", "Ribeirão das Neves", "Santa Luzia", "Ibirité", "Sabará", "Vespasiano", "Nova Lima"];
const kindLabels: Record<MarketKind, string> = { Online: "E-commerce / endpoint", Flyer: "Encarte digital", Receipt: "NFC-e" };

const brl = (value: number) => value.toLocaleString("pt-BR", { style: "currency", currency: "BRL" });

function problemOf(error: unknown): string {
  return error instanceof Error ? error.message : "Não deu certo.";
}

/** Sirene pela Web Audio API: sem arquivo de áudio, então não depende de rede nem de formato. */
function useSiren() {
  const context = useRef<AudioContext | null>(null);
  const timer = useRef<ReturnType<typeof setInterval> | null>(null);
  const [unlocked, setUnlocked] = useState(false);

  const unlock = useCallback(() => {
    context.current ??= new AudioContext();
    void context.current.resume();
    setUnlocked(true);
  }, []);

  const burst = useCallback(() => {
    const audio = context.current;

    if (!audio) {
      return;
    }

    const gain = audio.createGain();
    gain.gain.value = 1;
    gain.connect(audio.destination);
    const oscillator = audio.createOscillator();
    oscillator.type = "square";
    const start = audio.currentTime;

    // Dois tons alternando, como sirene de alarme.
    for (let step = 0; step < 6; step += 1) {
      oscillator.frequency.setValueAtTime(step % 2 === 0 ? 1320 : 880, start + step * 0.16);
    }

    oscillator.connect(gain);
    oscillator.start(start);
    oscillator.stop(start + 0.96);
  }, []);

  const stop = useCallback(() => {
    if (timer.current) {
      clearInterval(timer.current);
      timer.current = null;
    }
  }, []);

  const start = useCallback(() => {
    if (timer.current || !context.current) {
      return;
    }

    burst();
    timer.current = setInterval(burst, 1200);
  }, [burst]);

  useEffect(() => stop, [stop]);

  return { unlocked, unlock, start, stop, burst };
}

export function Radar({ http }: { http: AdminHttp }) {
  const [view, setView] = useState<"offers" | "compare" | "products" | "markets" | "ingest">("offers");
  const [muted, setMuted] = useState(false);
  const siren = useSiren();
  const data = useLoad(() => http.get<Overview>("/radar"), [http]);
  const overview = data.data;
  const open = overview?.unacknowledgedCount ?? 0;

  // Consulta curta enquanto a aba está aberta: o alarme dispara assim que aparece alerta sem reconhecimento.
  useEffect(() => {
    const timer = setInterval(() => void data.reload(), 8000);
    return () => clearInterval(timer);
  }, [data.reload]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    if (open > 0 && siren.unlocked && !muted) {
      siren.start();
    } else {
      siren.stop();
    }
  }, [open, siren.unlocked, muted]); // eslint-disable-line react-hooks/exhaustive-deps

  async function acknowledge(id?: string) {
    await http.post(id ? `/radar/alerts/${id}/acknowledge` : "/radar/alerts/acknowledge");
    setMuted(false);
    await data.reload();
  }

  return (
    <section className="admin-section radar">
      <style>{`
        @keyframes radar-pulse { 0%,100% { box-shadow: 0 0 0 0 rgba(239,68,68,.75); transform: scale(1); } 50% { box-shadow: 0 0 0 14px rgba(239,68,68,0); transform: scale(1.015); } }
        .radar-cards { display: grid; gap: 14px; grid-template-columns: repeat(auto-fill, minmax(280px, 1fr)); }
        .radar-card { padding: 16px; border-left: 5px solid #16a34a; display: grid; gap: 6px; }
        .radar-card.is-ringing { border-left-color: #ef4444; animation: radar-pulse 1s infinite; }
        .radar-price { font-size: 1.9rem; font-weight: 800; }
        .radar-saving { color: #16a34a; font-weight: 700; }
        .radar-bar { display: flex; flex-wrap: wrap; gap: 10px; align-items: center; margin-bottom: 14px; }
        .radar-table { width: 100%; border-collapse: collapse; }
        .radar-table th, .radar-table td { padding: 8px 10px; text-align: left; border-bottom: 1px solid rgba(128,128,128,.25); }
        .radar-table tr.is-cheaper td { font-weight: 700; color: #16a34a; }
        .radar-form { display: grid; gap: 10px; grid-template-columns: repeat(auto-fit, minmax(180px, 1fr)); margin-bottom: 16px; }
        .radar-form label { display: grid; gap: 4px; font-size: .85rem; }
        .radar input:not([type=checkbox]), .radar select, .radar textarea, .radar-scope input:not([type=checkbox]), .radar-scope select { background: #101014; color: #fff; border: 1px solid rgba(249,115,22,.45); border-radius: 8px; padding: 8px 10px; }
      `}</style>
      <ModuleHeading eyebrow="Radar" hint="Preços de bebidas em BH e Grande BH abaixo do site/BEES. Quando cai um preço, o mimo vai no WhatsApp de todas as lojas clientes." title="Radar de Ofertas" />

      <div className="radar-bar">
        {siren.unlocked ? (
          <>
            <button className="secondary-button secondary-button-small" onClick={siren.burst} type="button">🔔 Testar bip</button>
            <button className="secondary-button secondary-button-small" onClick={() => setMuted((value) => !value)} type="button">{muted ? "🔊 Reativar som" : "🔇 Silenciar som"}</button>
          </>
        ) : (
          <button className="primary-button" onClick={siren.unlock} type="button">🔊 Ativar som / desbloquear áudio</button>
        )}
        {open > 0 ? <button className="primary-button" onClick={() => void acknowledge()} type="button">✔ Reconhecer {open} alerta{open > 1 ? "s" : ""}</button> : null}
        {!overview?.dispatchConfigured ? <span className="muted">Envio por WhatsApp desligado (Radar:InstanceName não configurado): os alertas aparecem só aqui.</span> : null}
        {!siren.unlocked && open > 0 ? <strong style={{ color: "#ef4444" }}>Há {open} oferta(s) nova(s) — ative o som!</strong> : null}
      </div>

      <ErrorMessage message={data.error} />

      <SubTabs
        onChange={setView}
        options={[
          { value: "offers", label: `Oportunidades${open ? ` (${open})` : ""}` },
          { value: "compare", label: "Comparativo" },
          { value: "products", label: "Produtos" },
          { value: "markets", label: "Mercados" },
          { value: "ingest", label: "Encartes e notas" },
        ]}
        value={view}
      />

      {overview && view === "offers" ? <Offers alerts={overview.alerts} onAcknowledge={(id) => void acknowledge(id)} /> : null}
      {overview && view === "compare" ? <Compare rows={overview.comparison} /> : null}
      {overview && view === "products" ? <Products http={http} items={overview.products} onChanged={data.reload} /> : null}
      {overview && view === "markets" ? <Markets http={http} items={overview.markets} onChanged={data.reload} /> : null}
      {overview && view === "ingest" ? <Ingest http={http} markets={overview.markets} onChanged={data.reload} /> : null}
    </section>
  );
}

function Offers({ alerts, onAcknowledge }: { alerts: Alert[]; onAcknowledge: (id: string) => void }) {
  if (alerts.length === 0) {
    return <Empty>Nenhuma oferta abaixo do preço do site/BEES nas últimas 24 horas.</Empty>;
  }

  return (
    <div className="radar-cards">
      {alerts.map((alert) => (
        <article className={`card radar-card ${alert.acknowledged ? "" : "is-ringing"}`} key={alert.id}>
          <strong>🍺 {alert.product}</strong>
          <span className="muted">EAN {alert.ean} · {alert.market} ({alert.city})</span>
          <span className="radar-price">{brl(alert.price)}</span>
          <span className="muted">Site/BEES: {brl(alert.referencePrice)}</span>
          <span className="radar-saving">Economia: {brl(alert.savingPerUnit)} por unidade · {brl(alert.savingPerPack)} por fardo</span>
          <span className="muted">
            {formatDateTime(alert.createdAt)} · WhatsApp: {alert.sent} enviado(s), {alert.pending} na fila{alert.failed ? `, ${alert.failed} com falha` : ""}
          </span>
          {alert.acknowledged ? null : <button className="primary-button" onClick={() => onAcknowledge(alert.id)} type="button">Reconhecer</button>}
        </article>
      ))}
    </div>
  );
}

function Compare({ rows }: { rows: Row[] }) {
  if (rows.length === 0) {
    return <Empty>Ainda não há preços coletados. Cadastre produtos e mercados, ou lance um encarte/nota.</Empty>;
  }

  return (
    <div className="card" style={{ overflowX: "auto" }}>
      <table className="admin-table radar-table">
        <thead>
          <tr><th>Produto</th><th>EAN</th><th>Mercado</th><th>Cidade</th><th>Encontrado</th><th>Site/BEES</th><th>Economia/un.</th><th>Economia/fardo</th><th>Quando</th></tr>
        </thead>
        <tbody>
          {rows.map((row) => (
            <tr className={row.isCheaper ? "is-cheaper" : ""} key={`${row.productId}-${row.marketId}`}>
              <td>{row.product}</td><td>{row.ean}</td><td>{row.market}</td><td>{row.city}</td>
              <td>{brl(row.price)}</td><td>{brl(row.referencePrice)}</td>
              <td>{row.isCheaper ? brl(row.savingPerUnit) : "—"}</td><td>{row.isCheaper ? brl(row.savingPerPack) : "—"}</td>
              <td>{formatDateTime(row.collectedAt)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function Products({ http, items, onChanged }: { http: AdminHttp; items: Product[]; onChanged: () => Promise<void> }) {
  const [editing, setEditing] = useState<Product | null>(null);
  const [error, setError] = useState<string | null>(null);

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const values = new FormData(form);
    const body = {
      name: String(values.get("name")),
      ean: String(values.get("ean")),
      referencePrice: Number(String(values.get("referencePrice")).replace(",", ".")),
      unitsPerPack: Number(values.get("unitsPerPack")),
      isActive: true,
    };

    try {
      await (editing ? http.put(`/radar/products/${editing.id}`, { ...body, isActive: editing.isActive }) : http.post("/radar/products", body));
      setEditing(null);
      setError(null);
      form.reset();
      await onChanged();
    } catch (failure) {
      setError(problemOf(failure));
    }
  }

  return (
    <>
      <form className="radar-form card" key={editing?.id ?? "new"} onSubmit={save} style={{ padding: 16 }}>
        <label>Produto<input defaultValue={editing?.name} name="name" required /></label>
        <label>EAN<input defaultValue={editing?.ean} inputMode="numeric" name="ean" required /></label>
        <label>Preço site/BEES por unidade (R$)<input defaultValue={editing?.referencePrice} inputMode="decimal" name="referencePrice" required /></label>
        <label>Unidades por fardo<input defaultValue={editing?.unitsPerPack ?? 12} min={1} name="unitsPerPack" required type="number" /></label>
        <div style={{ display: "flex", gap: 8, alignItems: "end" }}>
          <button className="primary-button" type="submit">{editing ? "Salvar" : "Adicionar"}</button>
          {editing ? <button className="secondary-button secondary-button-small" onClick={() => setEditing(null)} type="button">Cancelar</button> : null}
        </div>
      </form>
      <ErrorMessage message={error} />
      {items.length === 0 ? <Empty>Nenhum produto monitorado.</Empty> : (
        <div className="card" style={{ overflowX: "auto" }}>
          <table className="admin-table radar-table">
            <thead><tr><th>Produto</th><th>EAN</th><th>Site/BEES</th><th>Fardo</th><th /></tr></thead>
            <tbody>
              {items.map((item) => (
                <tr key={item.id} style={item.isActive ? undefined : { opacity: 0.5 }}>
                  <td>{item.name}</td><td>{item.ean}</td><td>{brl(item.referencePrice)}</td><td>{item.unitsPerPack} un.</td>
                  <td style={{ whiteSpace: "nowrap" }}>
                    <button className="secondary-button secondary-button-small" onClick={() => setEditing(item)} type="button">Editar</button>{" "}
                    {item.isActive ? (
                      <button
                        className="secondary-button secondary-button-small"
                        onClick={() => void confirmDialog({ title: `Parar de monitorar ${item.name}?`, message: "O histórico fica guardado.", confirmLabel: "Parar" }).then(async (ok) => { if (ok) { await http.del(`/radar/products/${item.id}`); await onChanged(); } })}
                        type="button"
                      >Desativar</button>
                    ) : null}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}

function Markets({ http, items, onChanged }: { http: AdminHttp; items: Market[]; onChanged: () => Promise<void> }) {
  const [editing, setEditing] = useState<Market | null>(null);
  const [kind, setKind] = useState<MarketKind>("Online");
  const [error, setError] = useState<string | null>(null);

  useEffect(() => setKind(editing?.kind ?? "Online"), [editing]);

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const values = new FormData(form);
    const text = (name: string) => String(values.get(name) ?? "").trim() || null;
    const body = {
      name: String(values.get("name")),
      city: String(values.get("city")),
      kind,
      collectUrlTemplate: text("collectUrlTemplate"),
      pricePath: text("pricePath"),
      anchorPostalCode: text("anchorPostalCode"),
      flyerUrl: text("flyerUrl"),
      isActive: editing?.isActive ?? true,
    };

    try {
      await (editing ? http.put(`/radar/markets/${editing.id}`, body) : http.post("/radar/markets", body));
      setEditing(null);
      setError(null);
      form.reset();
      await onChanged();
    } catch (failure) {
      setError(problemOf(failure));
    }
  }

  return (
    <>
      <form className="radar-form card" key={editing?.id ?? "new"} onSubmit={save} style={{ padding: 16 }}>
        <label>Mercado / atacarejo<input defaultValue={editing?.name} name="name" required /></label>
        <label>Cidade
          <select defaultValue={editing?.city ?? cities[0]} name="city">{cities.map((city) => <option key={city}>{city}</option>)}</select>
        </label>
        <label>Tipo
          <select onChange={(event) => setKind(event.target.value as MarketKind)} value={kind}>
            {(Object.keys(kindLabels) as MarketKind[]).map((value) => <option key={value} value={value}>{kindLabels[value]}</option>)}
          </select>
        </label>
        <label>CEP âncora<input defaultValue={editing?.anchorPostalCode ?? ""} inputMode="numeric" name="anchorPostalCode" /></label>
        {kind === "Online" ? (
          <>
            <label>URL de coleta (https, com {"{ean}"} e {"{cep}"})<input defaultValue={editing?.collectUrlTemplate ?? ""} name="collectUrlTemplate" placeholder="https://loja.com/api/preco?ean={ean}&cep={cep}" /></label>
            <label>Caminho do preço no JSON<input defaultValue={editing?.pricePath ?? ""} name="pricePath" placeholder="data.price" /></label>
          </>
        ) : null}
        {kind === "Flyer" ? <label>Link do encarte<input defaultValue={editing?.flyerUrl ?? ""} name="flyerUrl" placeholder="https://…" /></label> : null}
        <div style={{ display: "flex", gap: 8, alignItems: "end" }}>
          <button className="primary-button" type="submit">{editing ? "Salvar" : "Adicionar"}</button>
          {editing ? <button className="secondary-button secondary-button-small" onClick={() => setEditing(null)} type="button">Cancelar</button> : null}
        </div>
      </form>
      <ErrorMessage message={error} />
      {items.length === 0 ? <Empty>Nenhum mercado cadastrado.</Empty> : (
        <div className="card" style={{ overflowX: "auto" }}>
          <table className="admin-table radar-table">
            <thead><tr><th>Mercado</th><th>Cidade</th><th>Tipo</th><th>Situação</th><th /></tr></thead>
            <tbody>
              {items.map((item) => (
                <tr key={item.id}>
                  <td>{item.name}{item.flyerUrl ? <> · <a href={item.flyerUrl} rel="noreferrer noopener" target="_blank">encarte</a></> : null}</td>
                  <td>{item.city}</td><td>{kindLabels[item.kind]}</td>
                  <td>
                    {!item.isActive ? "Inativo" : item.paused ? `⏸ Pausado (${item.lastProblem ?? "falhas seguidas"}) até ${item.pausedUntil ? formatDateTime(item.pausedUntil) : "—"}` : item.lastCollectedAt ? `OK · ${formatDateTime(item.lastCollectedAt)}` : "Aguardando"}
                  </td>
                  <td style={{ whiteSpace: "nowrap" }}>
                    <button className="secondary-button secondary-button-small" onClick={() => setEditing(item)} type="button">Editar</button>{" "}
                    {item.paused ? <button className="secondary-button secondary-button-small" onClick={() => void http.post(`/radar/markets/${item.id}/resume`).then(onChanged)} type="button">Retomar</button> : null}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}

function Ingest({ http, markets, onChanged }: { http: AdminHttp; markets: Market[]; onChanged: () => Promise<void> }) {
  const [marketId, setMarketId] = useState("");
  const [lines, setLines] = useState("");
  const [receipt, setReceipt] = useState("");
  const [message, setMessage] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const chosen = marketId || markets[0]?.id || "";

  async function run(action: () => Promise<{ created: number; message: string | null }>) {
    try {
      const result = await action();
      setError(null);
      setMessage(`${result.created} alerta(s) novo(s).${result.message ? ` ${result.message}` : ""}`);
      await onChanged();
    } catch (failure) {
      setMessage(null);
      setError(problemOf(failure));
    }
  }

  if (markets.length === 0) {
    return <Empty>Cadastre um mercado antes de lançar encartes ou notas.</Empty>;
  }

  return (
    <div className="card" style={{ padding: 16, display: "grid", gap: 14 }}>
      <label className="radar-form" style={{ display: "grid" }}>Mercado
        <select onChange={(event) => setMarketId(event.target.value)} value={chosen}>
          {markets.map((market) => <option key={market.id} value={market.id}>{market.name} — {market.city}</option>)}
        </select>
      </label>

      <div>
        <strong>Encarte (já lido pela IA/visão)</strong>
        <p className="muted">Uma linha por item: EAN e preço, separados por ponto e vírgula. Ex.: 7891991010023;4,99</p>
        <textarea onChange={(event) => setLines(event.target.value)} rows={5} style={{ width: "100%" }} value={lines} />
        <button
          className="primary-button"
          onClick={() => void run(() => http.post("/radar/flyers", {
            marketId: chosen,
            items: lines.split("\n").map((line) => line.split(";")).filter((parts) => parts.length >= 2)
              .map(([ean, price]) => ({ ean: ean.trim(), price: Number(price.trim().replace(".", "").replace(",", ".")) })),
          }))}
          type="button"
        >Lançar encarte</button>
      </div>

      <div>
        <strong>NFC-e bipada (SEFAZ-MG)</strong>
        <p className="muted">Cole a chave de 44 dígitos ou o endereço do QR Code.</p>
        <input onChange={(event) => setReceipt(event.target.value)} style={{ width: "100%" }} value={receipt} />
        <button className="primary-button" onClick={() => void run(() => http.post("/radar/receipts", { marketId: chosen, qrUrl: receipt }))} type="button">Ler nota</button>
      </div>

      {message ? <p>{message}</p> : null}
      <ErrorMessage message={error} />
    </div>
  );
}
