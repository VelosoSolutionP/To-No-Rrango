"use client";

import { useState, type FormEvent } from "react";
import { formatBRL, formatDateTime, type AdminHttp } from "@/lib/admin-api";
import { confirmDialog } from "../Dialog";
import { QuoteSavings } from "./QuoteSavings";
import { Empty, ErrorMessage, ModuleHeading, quantity, text, toDecimal, useAction, useLoad } from "./shared";

interface Line { id: string; name: string; unit: string; quantity: number }
interface Offer { lineId: string; unitPriceInCents: number; firstUnitPriceInCents: number }
interface Check { lineId: string; verdict: "Confirmed" | "Differs" | "NotFound" | "Unreadable"; documentPriceInCents: number | null }
type BidStatus = "Invited" | "Negotiating" | "Final" | "Declined" | "Won" | "Lost";

interface Bid {
  id: string;
  supplierName: string;
  phone: string | null;
  status: BidStatus;
  round: number;
  link: string;
  inviteText: string;
  offers: Offer[];
  terms: { freightInCents: number; deliveryDays: number | null; paymentDays: number | null; minimumOrderInCents: number; notes: string | null };
  documentName: string | null;
  documentChecks: Check[];
  firstTotalInCents: number;
  currentTotalInCents: number;
  orderText: string | null;
}

interface PlanSupplier { bidId: string; supplierName: string; itemsInCents: number; freightInCents: number; minimumOrderInCents: number; meetsMinimum: boolean; items: Array<{ lineId: string }> }

interface Quotation {
  id: string;
  title: string;
  status: "Open" | "Closed" | "Cancelled";
  deadline: string;
  lines: Line[];
  bids: Bid[];
  plan: { suppliers: PlanSupplier[]; totalInCents: number; savedInCents: number; missingLines: string[]; meetsMinimums: boolean } | null;
}

interface Summary { id: string; title: string; status: Quotation["status"]; createdAt: string; deadline: string; lines: number; suppliers: number; answered: number }
interface Message { supplierName: string; phone: string | null; text: string; sentByWhatsApp: boolean }
interface Supplier { id: string; name: string; tradeName: string | null; phone: string | null; isActive: boolean }
interface DraftLine { key: number; stockItemId: string | null; name: string; unit: string; quantity: string }

const bidLabels: Record<BidStatus, string> = {
  Invited: "Aguardando resposta",
  Negotiating: "Negociando",
  Final: "Preço final",
  Declined: "Não vai cotar",
  Won: "Compra fechada",
  Lost: "Não escolhido",
};
const statusLabels: Record<Quotation["status"], string> = { Open: "Aberta", Closed: "Comprada", Cancelled: "Cancelada" };

const whatsApp = (phone: string, message: string) => {
  const digits = phone.replace(/\D/g, "");
  return `https://wa.me/${digits.length <= 11 ? "55" : ""}${digits}?text=${encodeURIComponent(message)}`;
};

let nextKey = 1;
const emptyLine = (): DraftLine => ({ key: nextKey++, stockItemId: null, name: "", unit: "un", quantity: "" });

export function Quotations({ establishmentId, http }: { establishmentId: string; http: AdminHttp }) {
  const base = `/establishments/${establishmentId}/quotations`;
  const list = useLoad(() => http.get<Summary[]>(base), [establishmentId]);
  const [openId, setOpenId] = useState<string | null>(null);
  const [creating, setCreating] = useState(false);
  const [messages, setMessages] = useState<Message[]>([]);
  const [savingsKey, setSavingsKey] = useState(0);

  return (
    <section className="admin-section">
      <ModuleHeading eyebrow="Compras" title="Cotação com fornecedores" hint="O fornecedor preenche os preços e anexa o orçamento; o sistema confere o documento e negocia o preço para baixo.">
        <button className="primary-button" onClick={() => { setCreating(!creating); setOpenId(null); setMessages([]); }} type="button">{creating ? "Fechar" : "Nova cotação"}</button>
      </ModuleHeading>
      <QuoteSavings establishmentId={establishmentId} http={http} key={savingsKey} />
      <ErrorMessage message={list.error} />
      <Messages messages={messages} />
      {creating ? <NewQuotation establishmentId={establishmentId} http={http} onCreated={async (id, sent) => { setCreating(false); setOpenId(id); setMessages(sent); await list.reload(); }} /> : null}
      {openId ? (
        <Detail base={base} establishmentId={establishmentId} http={http} id={openId} key={openId} onBack={() => { setOpenId(null); setMessages([]); void list.reload(); }} onMessages={(sent) => { setMessages(sent); setSavingsKey((value) => value + 1); }} />
      ) : (
        <>
          {list.data?.length === 0 && !creating ? <Empty>Nenhuma cotação ainda. Cadastre os fornecedores e crie a primeira.</Empty> : null}
          {list.data?.map((item) => (
            <button className="card quote-row" key={item.id} onClick={() => { setOpenId(item.id); setCreating(false); }} type="button">
              <strong>{item.title}</strong>
              <span>{statusLabels[item.status]} · {item.answered} de {item.suppliers} responderam · {item.lines} item(ns) · prazo {formatDateTime(item.deadline)}</span>
            </button>
          ))}
        </>
      )}
    </section>
  );
}

function Messages({ messages }: { messages: Message[] }) {
  if (messages.length === 0) return null;

  return (
    <div className="card quote-messages">
      {messages.map((message) => (
        <p key={message.supplierName}>
          <strong>{message.supplierName}:</strong>{" "}
          {message.sentByWhatsApp ? "mensagem colocada na fila do WhatsApp da loja." : message.phone ? <a href={whatsApp(message.phone, message.text)} rel="noreferrer" target="_blank">Enviar pelo WhatsApp</a> : "sem telefone cadastrado, copie o link abaixo."}
        </p>
      ))}
    </div>
  );
}

function NewQuotation({ establishmentId, http, onCreated }: { establishmentId: string; http: AdminHttp; onCreated: (id: string, messages: Message[]) => Promise<void> }) {
  const suppliers = useLoad(() => http.get<Supplier[]>(`/establishments/${establishmentId}/suppliers`), [establishmentId]);
  const [lines, setLines] = useState<DraftLine[]>(() => [emptyLine()]);
  const [chosen, setChosen] = useState<string[]>([]);
  const [note, setNote] = useState<string | null>(null);
  const action = useAction();

  const change = (key: number, patch: Partial<DraftLine>) => setLines((current) => current.map((line) => (line.key === key ? { ...line, ...patch } : line)));

  async function fillFromStock() {
    await action.run(async () => {
      const low = await http.get<Array<{ stockItemId: string; name: string; unit: string; quantity: number }>>(`/establishments/${establishmentId}/quotations/suggestion`);
      setNote(low.length === 0 ? "Nada no estoque está no mínimo. Digite os itens." : `${low.length} item(ns) no estoque mínimo.`);
      if (low.length > 0) setLines(low.map((item) => ({ ...item, key: nextKey++, quantity: String(item.quantity).replace(".", ",") })));
    });
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const values = new FormData(event.currentTarget);
    await action.run(async () => {
      const result = await http.post<{ quotation: Quotation; messages: Message[] }>(`/establishments/${establishmentId}/quotations`, {
        title: text(values, "title") ?? "Compra da semana",
        hours: Number(values.get("hours")),
        mayMentionCompetition: values.get("mention") === "on",
        supplierIds: chosen,
        lines: lines.filter((line) => line.name.trim()).map((line) => ({ stockItemId: line.stockItemId, name: line.name, unit: line.unit, quantity: toDecimal(line.quantity) })),
      });
      await onCreated(result.quotation.id, result.messages);
    });
  }

  const active = suppliers.data?.filter((supplier) => supplier.isActive) ?? [];

  return (
    <form className="card quote-form" onSubmit={submit}>
      <label>Nome da cotação<input defaultValue="Compra da semana" maxLength={120} name="title" /></label>
      <div className="quote-tools">
        <h3>O que comprar</h3>
        <button className="secondary-button" disabled={action.busy} onClick={() => void fillFromStock()} type="button">Puxar o que está acabando</button>
      </div>
      {note ? <p className="muted">{note}</p> : null}
      {lines.map((line) => (
        <div className="quote-line" key={line.key}>
          <input aria-label="Produto" onChange={(event) => change(line.key, { name: event.target.value, stockItemId: null })} placeholder="Produto" value={line.name} />
          <input aria-label="Quantidade" inputMode="decimal" onChange={(event) => change(line.key, { quantity: event.target.value })} placeholder="Qtd" value={line.quantity} />
          <input aria-label="Unidade" maxLength={10} onChange={(event) => change(line.key, { unit: event.target.value })} placeholder="un" value={line.unit} />
          <button aria-label="Tirar item" className="secondary-button" onClick={() => setLines((current) => current.filter((item) => item.key !== line.key))} type="button">✕</button>
        </div>
      ))}
      <button className="secondary-button" onClick={() => setLines((current) => [...current, emptyLine()])} type="button">+ Item</button>
      <h3>Fornecedores</h3>
      <ErrorMessage message={suppliers.error} />
      {suppliers.data && active.length === 0 ? <p className="muted">Cadastre fornecedores na aba Fornecedores, com o telefone.</p> : null}
      {active.map((supplier) => (
        <label className="quote-check" key={supplier.id}>
          <input checked={chosen.includes(supplier.id)} onChange={(event) => setChosen((current) => (event.target.checked ? [...current, supplier.id] : current.filter((id) => id !== supplier.id)))} type="checkbox" />
          {supplier.tradeName ?? supplier.name} <span className="muted">{supplier.phone ?? "sem telefone"}</span>
        </label>
      ))}
      <label>Prazo para responder
        <select defaultValue="48" name="hours">
          <option value="24">24 horas</option>
          <option value="48">48 horas</option>
          <option value="72">3 dias</option>
          <option value="168">7 dias</option>
        </select>
      </label>
      <label className="quote-check">
        <input defaultChecked name="mention" type="checkbox" />
        Permitir usar na negociação o que os outros ofereceram: o preço pedido fica abaixo do melhor recebido, e frete ou prazo melhores são citados só quando for verdade. Nomes nunca aparecem.
      </label>
      <ErrorMessage message={action.error} />
      <button className="primary-button" disabled={action.busy || chosen.length === 0} type="submit">Pedir cotação</button>
    </form>
  );
}

function Detail({ base, establishmentId, http, id, onBack, onMessages }: { base: string; establishmentId: string; http: AdminHttp; id: string; onBack: () => void; onMessages: (messages: Message[]) => void }) {
  const current = useLoad(() => http.get<Quotation>(`${base}/${id}`), [id]);
  const action = useAction(current.reload);
  const [copied, setCopied] = useState<string | null>(null);
  const data = current.data;

  if (!data) return <ErrorMessage message={current.error} />;

  const lineOf = (lineId: string) => data.lines.find((line) => line.id === lineId);
  const cheapest = (lineId: string) => Math.min(...data.bids.filter((bid) => bid.status !== "Declined").flatMap((bid) => bid.offers).filter((offer) => offer.lineId === lineId).map((offer) => offer.unitPriceInCents));
  const answered = data.bids.filter((bid) => bid.offers.length > 0 && bid.status !== "Declined");

  async function buy(bidId: string | null, label: string) {
    if (!(await confirmDialog({ title: `Fechar a compra ${label}?`, message: "A cotação será encerrada e o pedido vai para o(s) fornecedor(es).", confirmLabel: "Fechar compra" }))) return;
    await action.run(async () => onMessages((await http.post<{ messages: Message[] }>(`${base}/${id}/award`, { bidId })).messages));
  }

  async function download(bid: Bid) {
    await action.run(async () => {
      const url = URL.createObjectURL(await http.file(`/establishments/${establishmentId}/quotation-bids/${bid.id}/document`));
      const link = document.createElement("a");
      link.href = url;
      link.download = bid.documentName ?? "orcamento";
      link.click();
      URL.revokeObjectURL(url);
    });
  }

  return (
    <>
      <div className="quote-tools">
        <button className="secondary-button" onClick={onBack} type="button">← Todas as cotações</button>
        <button className="secondary-button" onClick={() => void current.reload()} type="button">Atualizar</button>
        {data.status === "Open" ? <button className="secondary-button" onClick={async () => { if (await confirmDialog({ title: "Cancelar esta cotação?", confirmLabel: "Cancelar cotação", cancelLabel: "Voltar" })) await action.run(() => http.post(`${base}/${id}/cancel`)); }} type="button">Cancelar cotação</button> : null}
      </div>
      <h3>{data.title} · {statusLabels[data.status]}</h3>
      <p className="muted">Prazo: {formatDateTime(data.deadline)}</p>
      <ErrorMessage message={action.error ?? current.error} />

      {data.plan ? (
        <div className="card quote-plan">
          <p className="eyebrow">Melhor compra agora</p>
          <strong>{formatBRL(data.plan.totalInCents)}</strong>
          {data.plan.savedInCents > 0 ? <p className="quote-saved">Já negociado para baixo: {formatBRL(data.plan.savedInCents)}</p> : null}
          <ul>
            {data.plan.suppliers.map((supplier) => (
              <li key={supplier.bidId}>
                <b>{supplier.supplierName}</b>: {supplier.items.map((item) => lineOf(item.lineId)?.name).join(", ")} · {formatBRL(supplier.itemsInCents)}
                {supplier.freightInCents ? ` + frete ${formatBRL(supplier.freightInCents)}` : " · frete grátis"}
                {!supplier.meetsMinimum ? <em> (abaixo do pedido mínimo de {formatBRL(supplier.minimumOrderInCents)})</em> : null}
              </li>
            ))}
          </ul>
          {data.plan.missingLines.length ? <p className="form-error">Ninguém cotou: {data.plan.missingLines.map((lineId) => lineOf(lineId)?.name).join(", ")}.</p> : null}
          <button className="primary-button" disabled={action.busy} onClick={() => void buy(null, "pela melhor combinação")} type="button">Comprar assim</button>
        </div>
      ) : null}

      {answered.length ? (
        <div className="card quote-table">
          <table>
            <thead>
              <tr><th>Item</th>{answered.map((bid) => <th key={bid.id}>{bid.supplierName}</th>)}</tr>
            </thead>
            <tbody>
              {data.lines.map((line) => (
                <tr key={line.id}>
                  <th>{quantity(line.quantity)} {line.unit} · {line.name}</th>
                  {answered.map((bid) => {
                    const offer = bid.offers.find((item) => item.lineId === line.id);
                    const check = bid.documentChecks.find((item) => item.lineId === line.id);
                    return (
                      <td className={offer && offer.unitPriceInCents === cheapest(line.id) ? "is-best" : ""} key={bid.id}>
                        {offer ? (
                          <>
                            <b>{formatBRL(offer.unitPriceInCents)}</b>
                            {offer.firstUnitPriceInCents > offer.unitPriceInCents ? <s>{formatBRL(offer.firstUnitPriceInCents)}</s> : null}
                            {check?.verdict === "Confirmed" ? <small>✓ confere com o documento</small> : null}
                            {check?.verdict === "Differs" ? <small className="is-warn">⚠ no documento: {formatBRL(check.documentPriceInCents ?? 0)}</small> : null}
                            {check?.verdict === "NotFound" ? <small className="is-warn">⚠ não achei no documento</small> : null}
                            {check?.verdict === "Unreadable" ? <small className="is-warn">⚠ foto ou digitalizado: confira você</small> : null}
                          </>
                        ) : "-"}
                      </td>
                    );
                  })}
                </tr>
              ))}
            </tbody>
          </table>
          <p className="muted">Os preços do quadro são os negociados. A conferência com o documento é sobre o primeiro preço informado.</p>
        </div>
      ) : null}

      {data.bids.map((bid) => {
        const reduction = bid.firstTotalInCents > 0 ? ((bid.firstTotalInCents - bid.currentTotalInCents) / bid.firstTotalInCents) * 100 : 0;
        return (
          <div className="card quote-bid" key={bid.id}>
            <div>
              <strong>{bid.supplierName}</strong>
              <span>{bidLabels[bid.status]}{bid.round ? ` · ${bid.round} rodada(s)` : ""}</span>
            </div>
            {bid.offers.length ? (
              <p>
                {formatBRL(bid.currentTotalInCents)}
                {reduction > 0 ? <> · baixou {reduction.toLocaleString("pt-BR", { maximumFractionDigits: 1 })}% {reduction >= 5 ? "✅ meta atingida" : ""}</> : null}
                {bid.terms.deliveryDays !== null ? ` · entrega ${bid.terms.deliveryDays} dia(s)` : ""}
                {bid.terms.paymentDays !== null ? ` · paga em ${bid.terms.paymentDays} dia(s)` : ""}
              </p>
            ) : null}
            {bid.terms.notes ? <p className="muted">“{bid.terms.notes}”</p> : null}
            {bid.orderText ? <pre>{bid.orderText}</pre> : null}
            <div className="quote-tools">
              {bid.documentName ? <button className="secondary-button" onClick={() => void download(bid)} type="button">Baixar documento</button> : null}
              {data.status === "Open" ? (
                <>
                  <button className="secondary-button" onClick={() => { void navigator.clipboard.writeText(bid.link); setCopied(bid.id); }} type="button">{copied === bid.id ? "Link copiado" : "Copiar link"}</button>
                  {bid.phone ? <a className="secondary-button" href={whatsApp(bid.phone, bid.inviteText)} rel="noreferrer" target="_blank">WhatsApp</a> : null}
                  {bid.status === "Final" ? <button className="secondary-button" disabled={action.busy} onClick={() => void action.run(async () => onMessages((await http.post<{ messages: Message[] }>(`/establishments/${establishmentId}/quotation-bids/${bid.id}/reopen`)).messages))} type="button">Pedir mais uma rodada</button> : null}
                  {bid.offers.length && bid.status !== "Declined" ? <button className="secondary-button" disabled={action.busy} onClick={() => void buy(bid.id, `só com ${bid.supplierName}`)} type="button">Comprar tudo deste</button> : null}
                </>
              ) : null}
              {bid.status === "Won" && bid.phone && bid.orderText ? <a className="primary-button" href={whatsApp(bid.phone, bid.orderText)} rel="noreferrer" target="_blank">Enviar pedido pelo WhatsApp</a> : null}
            </div>
          </div>
        );
      })}
    </>
  );
}
