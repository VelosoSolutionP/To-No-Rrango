"use client";

import { useState } from "react";
import { formatBRL, formatDateTime, type AdminHttp } from "@/lib/admin-api";
import { Empty, ErrorMessage, ModuleHeading, useLoad } from "./shared";

interface Coupon {
  id: string;
  code: string;
  description: string | null;
  kind: CouponKind;
  firstOrderOnly: boolean;
  value: number;
  minimumOrderInCents: number;
  maxUses: number | null;
  usedCount: number;
  validUntil: string | null;
  isActive: boolean;
}

type CouponKind = "Percent" | "Fixed" | "FreeDelivery";

const empty = { firstOrderOnly: false, code: "", description: "", kind: "Percent" as CouponKind, value: "10", minimum: "", maxUses: "", validUntil: "" };

function discountLabel(coupon: Coupon) {
  if (coupon.kind === "FreeDelivery") {
    return "entrega grátis";
  }

  return coupon.kind === "Percent" ? `${coupon.value}% de desconto` : `${formatBRL(coupon.value)} de desconto`;
}

export function Coupons({ http, establishmentId }: { http: AdminHttp; establishmentId: string }) {
  const base = `/establishments/${establishmentId}/coupons`;
  const list = useLoad(() => http.get<Coupon[]>(base), [establishmentId]);
  const [form, setForm] = useState(empty);
  const [error, setError] = useState<string | null>(null);

  async function create(event: React.FormEvent) {
    event.preventDefault();
    setError(null);
    const value = Number(form.value.replace(",", "."));
    const minimum = Number(form.minimum.replace(",", ".") || 0);

    try {
      await http.post(base, {
        code: form.code,
        description: form.description || null,
        kind: form.kind,
        value: form.kind === "FreeDelivery" ? 0 : form.kind === "Percent" ? Math.round(value) : Math.round(value * 100),
        firstOrderOnly: form.firstOrderOnly,
        minimumOrderInCents: Math.round(minimum * 100),
        maxUses: form.maxUses ? Number(form.maxUses) : null,
        validUntil: form.validUntil ? new Date(`${form.validUntil}T23:59:59`).toISOString() : null,
        isActive: true,
      });
      setForm(empty);
      await list.reload();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : "Não foi possível salvar o cupom.");
    }
  }

  async function toggle(coupon: Coupon) {
    await http.put(`${base}/${coupon.id}`, {
      code: coupon.code,
      description: coupon.description,
      kind: coupon.kind,
      value: coupon.value,
      minimumOrderInCents: coupon.minimumOrderInCents,
      maxUses: coupon.maxUses,
      validUntil: coupon.validUntil,
      firstOrderOnly: coupon.firstOrderOnly,
      isActive: !coupon.isActive,
    });
    await list.reload();
  }

  async function remove(coupon: Coupon) {
    if (!window.confirm(`Apagar o cupom ${coupon.code}?`)) {
      return;
    }

    await http.del(`${base}/${coupon.id}`);
    await list.reload();
  }

  return (
    <section className="admin-section">
      <ModuleHeading eyebrow="Vendas" title="Cupons" hint="Códigos de desconto para os clientes da sua loja. O cliente digita no carrinho e o desconto aparece na hora." />
      <ErrorMessage message={list.error ?? error} />

      <form className="card module-form promo-form" onSubmit={create}>
        <h3>Novo cupom</h3>
        <label>Código (o cliente digita)<input maxLength={20} onChange={(event) => setForm({ ...form, code: event.target.value })} placeholder="BEMVINDO10" required value={form.code} /></label>
        <label>Tipo
          <select onChange={(event) => setForm({ ...form, kind: event.target.value as CouponKind })} value={form.kind}>
            <option value="Percent">Porcentagem (%)</option>
            <option value="Fixed">Valor em reais (R$)</option>
            <option value="FreeDelivery">Entrega grátis</option>
          </select>
        </label>
        {form.kind === "FreeDelivery" ? null : (
          <label>{form.kind === "Percent" ? "Desconto (%)" : "Desconto (R$)"}<input inputMode="decimal" onChange={(event) => setForm({ ...form, value: event.target.value })} required value={form.value} /></label>
        )}
        <label><input checked={form.firstOrderOnly} onChange={(event) => setForm({ ...form, firstOrderOnly: event.target.checked })} type="checkbox" /> Só na primeira compra</label>
        <label>Pedido mínimo (R$, opcional)<input inputMode="decimal" onChange={(event) => setForm({ ...form, minimum: event.target.value })} value={form.minimum} /></label>
        <label>Limite de usos (opcional)<input inputMode="numeric" onChange={(event) => setForm({ ...form, maxUses: event.target.value })} value={form.maxUses} /></label>
        <label>Vale até (opcional)<input onChange={(event) => setForm({ ...form, validUntil: event.target.value })} type="date" value={form.validUntil} /></label>
        <label>Observação (só você vê)<input maxLength={120} onChange={(event) => setForm({ ...form, description: event.target.value })} value={form.description} /></label>
        <button className="primary-button" type="submit">Criar cupom</button>
      </form>

      <Cashback base={`/establishments/${establishmentId}/cashback`} http={http} />

      <WinBack base={`/establishments/${establishmentId}/winback`} coupons={list.data ?? []} http={http} />

      <h3>Seus cupons</h3>
      {list.data && list.data.length === 0 ? <Empty>Nenhum cupom ainda. Crie o primeiro acima e divulgue o código para os clientes.</Empty> : null}
      <table className="admin-table">
        <tbody>
          {list.data?.map((coupon) => (
            <tr key={coupon.id}>
              <td><strong>{coupon.code}</strong><br /><small>{coupon.description}</small></td>
              <td>{discountLabel(coupon)}{coupon.firstOrderOnly ? <><br /><small>só 1ª compra</small></> : null}</td>
              <td>{coupon.minimumOrderInCents > 0 ? `a partir de ${formatBRL(coupon.minimumOrderInCents)}` : "sem mínimo"}</td>
              <td>{coupon.usedCount}{coupon.maxUses ? ` de ${coupon.maxUses}` : ""} uso(s)</td>
              <td>{coupon.validUntil ? `até ${formatDateTime(coupon.validUntil).slice(0, 10)}` : "sem prazo"}</td>
              <td>
                <button className="secondary-button" onClick={() => toggle(coupon)} type="button">{coupon.isActive ? "Pausar" : "Ativar"}</button>{" "}
                <button className="secondary-button" onClick={() => remove(coupon)} type="button">Apagar</button>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </section>
  );
}

interface WinBackSettings {
  isEnabled: boolean;
  couponId: string | null;
  inactiveDays: number;
  waitingCount: number;
  dailyLimit: number;
}

function WinBack({ base, coupons, http }: { base: string; coupons: Coupon[]; http: AdminHttp }) {
  const current = useLoad(() => http.get<WinBackSettings>(base), [base]);
  const [draft, setDraft] = useState<{ couponId: string; days: string } | null>(null);
  const [error, setError] = useState<string | null>(null);

  if (!current.data) {
    return <ErrorMessage message={current.error} />;
  }

  const data = current.data;
  const couponId = draft?.couponId ?? data.couponId ?? "";
  const days = draft?.days ?? String(data.inactiveDays);

  async function save(isEnabled: boolean) {
    setError(null);

    try {
      await http.put(base, { isEnabled, couponId: couponId || null, inactiveDays: Number(days) });
      setDraft(null);
      await current.reload();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : "Não foi possível salvar.");
    }
  }

  return (
    <div className="card module-form promo-form">
      <h3>Chamar de volta quem sumiu {data.isEnabled ? "(ligado)" : "(desligado)"}</h3>
      <p>
        O sistema manda um convite com cupom pelo WhatsApp da loja para quem parou de pedir. No máximo {data.dailyLimit} por dia,
        das 10h às 20h, a mesma pessoa no máximo a cada 90 dias. Quem responder SAIR não recebe mais.
      </p>
      <p><strong>{data.waitingCount}</strong> cliente(s) se encaixam hoje.</p>
      <ErrorMessage message={error} />
      <label>Cupom do convite
        <select onChange={(event) => setDraft({ couponId: event.target.value, days })} value={couponId}>
          <option value="">Escolha um cupom</option>
          {coupons.filter((coupon) => coupon.isActive).map((coupon) => <option key={coupon.id} value={coupon.id}>{coupon.code} ({discountLabel(coupon)})</option>)}
        </select>
      </label>
      <label>Sem pedir há quantos dias<input inputMode="numeric" onChange={(event) => setDraft({ couponId, days: event.target.value })} value={days} /></label>
      <button className="primary-button" onClick={() => save(true)} type="button">{data.isEnabled ? "Salvar" : "Ligar convites"}</button>
      {data.isEnabled ? <button className="secondary-button" onClick={() => save(false)} type="button">Desligar</button> : null}
    </div>
  );
}

interface CashbackSettings {
  isEnabled: boolean;
  percent: number;
  validDays: number;
  customersWithBalance: number;
  outstandingInCents: number;
}

function Cashback({ base, http }: { base: string; http: AdminHttp }) {
  const current = useLoad(() => http.get<CashbackSettings>(base), [base]);
  const [draft, setDraft] = useState<{ percent: string; days: string } | null>(null);
  const [error, setError] = useState<string | null>(null);

  if (!current.data) {
    return <ErrorMessage message={current.error} />;
  }

  const data = current.data;
  const percent = draft?.percent ?? String(data.percent);
  const days = draft?.days ?? String(data.validDays);

  async function save(isEnabled: boolean) {
    setError(null);

    try {
      await http.put(base, { isEnabled, percent: Number(percent), validDays: Number(days) });
      setDraft(null);
      await current.reload();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : "Não foi possível salvar.");
    }
  }

  return (
    <div className="card module-form promo-form">
      <h3>Cashback {data.isEnabled ? "(ligado)" : "(desligado)"}</h3>
      <p>
        Quando o pedido é entregue, uma parte do valor dos produtos volta como saldo para o próximo pedido na sua loja. No cardápio o cliente
        confirma um código no WhatsApp para usar; no pedido pelo WhatsApp o saldo entra sozinho.
      </p>
      <p><strong>{data.customersWithBalance}</strong> cliente(s) com saldo, {formatBRL(data.outstandingInCents)} no total.</p>
      <ErrorMessage message={error} />
      <label>Volta como saldo (%)<input inputMode="numeric" onChange={(event) => setDraft({ percent: event.target.value, days })} value={percent} /></label>
      <label>Saldo vale por (dias)<input inputMode="numeric" onChange={(event) => setDraft({ percent, days: event.target.value })} value={days} /></label>
      <button className="primary-button" onClick={() => save(true)} type="button">{data.isEnabled ? "Salvar" : "Ligar cashback"}</button>
      {data.isEnabled ? <button className="secondary-button" onClick={() => save(false)} type="button">Desligar</button> : null}
    </div>
  );
}
