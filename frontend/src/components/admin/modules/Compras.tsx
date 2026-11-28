"use client";

import { useState, type FormEvent } from "react";
import { formatDateTime, type AdminHttp } from "@/lib/admin-api";
import { confirmDialog } from "../Dialog";
import { Empty, ErrorMessage, ModuleHeading, SubTabs, useLoad } from "./shared";

interface ShopItem {
  productId: string;
  name: string;
  ean: string;
  referencePrice: number;
  unitsPerPack: number;
  bestPrice: number | null;
  bestMarket: string | null;
  bestCity: string | null;
  savingPerUnit: number | null;
  cheaperThanReference: boolean;
  salePrice: number | null;
}

interface Shop { links: Array<{ name: string; url: string }>; items: ShopItem[] }

interface Bi {
  days: number;
  spent: number;
  saved: number;
  estimatedProfit: number;
  marginPercent: number | null;
  purchases: number;
  purchasesWithoutSalePrice: number;
  bySource: Array<{ source: string; spent: number; saved: number; purchases: number }>;
  recent: Array<{ id: string; product: string; source: string; quantity: number; unitPrice: number; referencePrice: number; saved: number; profit: number | null; createdAt: string }>;
}

const brl = (value: number) => value.toLocaleString("pt-BR", { style: "currency", currency: "BRL" });

/** Compras: atalhos para BEES e Zé, a conferência de preço do Radar e o BI de economia e lucro da loja. */
export function Compras({ http, establishmentId }: { http: AdminHttp; establishmentId: string }) {
  const [view, setView] = useState<"shop" | "bi">("shop");
  const [days, setDays] = useState("30");
  const [error, setError] = useState<string | null>(null);
  const [buying, setBuying] = useState<ShopItem | null>(null);
  const shop = useLoad(() => http.get<Shop>(`/radar/shop/${establishmentId}`), [establishmentId]);
  const bi = useLoad(() => http.get<Bi>(`/radar/shop/${establishmentId}/bi?days=${days}`), [establishmentId, days]);

  async function register(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const values = new FormData(event.currentTarget);
    const number = (name: string) => Number(String(values.get(name) ?? "").replace(",", "."));

    try {
      await http.post(`/radar/shop/${establishmentId}/purchases`, {
        productId: buying!.productId,
        source: String(values.get("source")),
        quantity: number("quantity"),
        unitPrice: number("unitPrice"),
        salePrice: values.get("salePrice") ? number("salePrice") : null,
      });
      setBuying(null);
      setError(null);
      await Promise.all([bi.reload(), shop.reload()]);
      setView("bi");
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : "Não consegui registrar a compra.");
    }
  }

  return (
    <section className="admin-section radar-scope">
      <style>{`.radar input:not([type=checkbox]), .radar select, .radar textarea, .radar-scope input:not([type=checkbox]), .radar-scope select { background: #101014; color: #fff; border: 1px solid rgba(249,115,22,.45); border-radius: 8px; padding: 8px 10px; }`}</style>
      <ModuleHeading eyebrow="Radar" hint="Confira onde está mais barato, compre direto no BEES ou no Zé e registre: o BI mostra quanto você economizou e o lucro." title="Compras" />
      <SubTabs onChange={setView} options={[{ value: "shop", label: "Comprar" }, { value: "bi", label: "Economia e lucro" }]} value={view} />
      <ErrorMessage message={shop.error ?? bi.error ?? error} />

      {view === "shop" && shop.data ? (
        <>
          <div style={{ display: "flex", gap: 10, flexWrap: "wrap", marginBottom: 14 }}>
            {shop.data.links.map((link) => (
              <a className="primary-button" href={link.url} key={link.url} rel="noreferrer noopener" target="_blank">🛒 Abrir {link.name}</a>
            ))}
          </div>
          {shop.data.items.length === 0 ? <Empty>Nenhum produto no Radar ainda.</Empty> : (
            <div className="card" style={{ overflowX: "auto" }}>
              <table className="admin-table">
                <thead><tr><th align="left">Produto</th><th align="left">BEES (ref.)</th><th align="left">Melhor preço agora</th><th align="left">Onde</th><th align="left">Economia/fardo</th><th /></tr></thead>
                <tbody>
                  {shop.data.items.map((item) => (
                    <tr key={item.productId} style={item.cheaperThanReference ? { color: "#16a34a", fontWeight: 700 } : undefined}>
                      <td>{item.name}</td>
                      <td>{brl(item.referencePrice)}</td>
                      <td>{item.bestPrice === null ? "—" : brl(item.bestPrice)}</td>
                      <td>{item.bestMarket ? `${item.bestMarket} (${item.bestCity})` : "Sem coleta recente"}</td>
                      <td>{item.cheaperThanReference && item.savingPerUnit ? brl(item.savingPerUnit * item.unitsPerPack) : "—"}</td>
                      <td><button className="secondary-button secondary-button-small" onClick={() => setBuying(item)} type="button">Registrar compra</button></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
          {buying ? (
            <form className="card" key={buying.productId} onSubmit={register} style={{ padding: 16, marginTop: 14, display: "grid", gap: 10, gridTemplateColumns: "repeat(auto-fit, minmax(170px, 1fr))" }}>
              <strong style={{ gridColumn: "1 / -1" }}>Compra de {buying.name}</strong>
              <label>Onde comprou
                <select defaultValue="BEES" name="source"><option>BEES</option><option>Zé Delivery</option><option>Atacarejo</option><option>Outro</option></select>
              </label>
              <label>Quantidade (unidades)<input defaultValue={buying.unitsPerPack} min={1} name="quantity" required type="number" /></label>
              <label>Preço pago por unidade (R$)<input defaultValue={buying.bestPrice ?? buying.referencePrice} inputMode="decimal" name="unitPrice" required /></label>
              <label>Preço de venda por unidade (R$)<input defaultValue={buying.salePrice ?? ""} inputMode="decimal" name="salePrice" placeholder="vazio = usa o do cardápio" /></label>
              <div style={{ display: "flex", gap: 8, alignItems: "end" }}>
                <button className="primary-button" type="submit">Registrar</button>
                <button className="secondary-button secondary-button-small" onClick={() => setBuying(null)} type="button">Cancelar</button>
              </div>
            </form>
          ) : null}
        </>
      ) : null}

      {view === "bi" && bi.data ? (
        <>
          <SubTabs onChange={setDays} options={[{ value: "7", label: "7 dias" }, { value: "30", label: "30 dias" }, { value: "90", label: "90 dias" }]} value={days} />
          <div style={{ display: "grid", gap: 14, gridTemplateColumns: "repeat(auto-fit, minmax(200px, 1fr))", margin: "14px 0" }}>
            <div className="card" style={{ padding: 16 }}><p className="muted">Economizou vs. site/BEES</p><strong style={{ fontSize: "1.8rem", color: bi.data.saved >= 0 ? "#16a34a" : "#ef4444" }}>{brl(bi.data.saved)}</strong></div>
            <div className="card" style={{ padding: 16 }}><p className="muted">Lucro estimado</p><strong style={{ fontSize: "1.8rem" }}>{brl(bi.data.estimatedProfit)}</strong>{bi.data.marginPercent !== null ? <p className="muted">margem de {bi.data.marginPercent.toString().replace(".", ",")}%</p> : null}</div>
            <div className="card" style={{ padding: 16 }}><p className="muted">Gasto em compras</p><strong style={{ fontSize: "1.8rem" }}>{brl(bi.data.spent)}</strong><p className="muted">{bi.data.purchases} compra(s)</p></div>
          </div>
          {bi.data.purchasesWithoutSalePrice > 0 ? <p className="muted">{bi.data.purchasesWithoutSalePrice} compra(s) sem preço de venda ficaram fora do lucro. Cadastre o EAN no produto do cardápio ou informe o preço ao registrar.</p> : null}
          {bi.data.bySource.length > 0 ? (
            <div className="card" style={{ padding: 16, marginBottom: 14 }}>
              <strong>Por origem</strong>
              {bi.data.bySource.map((row) => (
                <div key={row.source} style={{ display: "flex", justifyContent: "space-between", padding: "6px 0" }}>
                  <span>{row.source} · {row.purchases} compra(s)</span><span>gastou {brl(row.spent)} · economizou {brl(row.saved)}</span>
                </div>
              ))}
            </div>
          ) : null}
          {bi.data.recent.length === 0 ? <Empty>Nenhuma compra registrada no período.</Empty> : (
            <div className="card" style={{ overflowX: "auto" }}>
              <table className="admin-table">
                <thead><tr><th align="left">Quando</th><th align="left">Produto</th><th align="left">Origem</th><th align="left">Qtd.</th><th align="left">Pago/un.</th><th align="left">Economizou</th><th align="left">Lucro</th><th /></tr></thead>
                <tbody>
                  {bi.data.recent.map((row) => (
                    <tr key={row.id}>
                      <td>{formatDateTime(row.createdAt)}</td><td>{row.product}</td><td>{row.source}</td><td>{row.quantity}</td><td>{brl(row.unitPrice)}</td>
                      <td>{brl(row.saved)}</td><td>{row.profit === null ? "—" : brl(row.profit)}</td>
                      <td><button className="secondary-button secondary-button-small" onClick={() => void confirmDialog({ title: "Apagar esta compra?", message: "Ela sai do BI.", confirmLabel: "Apagar" }).then(async (ok) => { if (ok) { await http.del(`/radar/shop/${establishmentId}/purchases/${row.id}`); await bi.reload(); } })} type="button">Apagar</button></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </>
      ) : null}
    </section>
  );
}
