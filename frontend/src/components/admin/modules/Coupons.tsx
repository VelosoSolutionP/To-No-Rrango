"use client";

import { useState } from "react";
import { formatBRL, formatDateTime, type AdminHttp } from "@/lib/admin-api";
import { Empty, ErrorMessage, ModuleHeading, useLoad } from "./shared";

interface Coupon {
  id: string;
  code: string;
  description: string | null;
  kind: "Percent" | "Fixed";
  value: number;
  minimumOrderInCents: number;
  maxUses: number | null;
  usedCount: number;
  validUntil: string | null;
  isActive: boolean;
}

const empty = { code: "", description: "", kind: "Percent" as "Percent" | "Fixed", value: "10", minimum: "", maxUses: "", validUntil: "" };

function discountLabel(coupon: Coupon) {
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
        value: form.kind === "Percent" ? Math.round(value) : Math.round(value * 100),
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

      <form className="card module-form" onSubmit={create}>
        <h3>Novo cupom</h3>
        <label>Código (o cliente digita)<input maxLength={20} onChange={(event) => setForm({ ...form, code: event.target.value })} placeholder="BEMVINDO10" required value={form.code} /></label>
        <label>Tipo
          <select onChange={(event) => setForm({ ...form, kind: event.target.value as "Percent" | "Fixed" })} value={form.kind}>
            <option value="Percent">Porcentagem (%)</option>
            <option value="Fixed">Valor em reais (R$)</option>
          </select>
        </label>
        <label>{form.kind === "Percent" ? "Desconto (%)" : "Desconto (R$)"}<input inputMode="decimal" onChange={(event) => setForm({ ...form, value: event.target.value })} required value={form.value} /></label>
        <label>Pedido mínimo (R$, opcional)<input inputMode="decimal" onChange={(event) => setForm({ ...form, minimum: event.target.value })} value={form.minimum} /></label>
        <label>Limite de usos (opcional)<input inputMode="numeric" onChange={(event) => setForm({ ...form, maxUses: event.target.value })} value={form.maxUses} /></label>
        <label>Vale até (opcional)<input onChange={(event) => setForm({ ...form, validUntil: event.target.value })} type="date" value={form.validUntil} /></label>
        <label>Observação (só você vê)<input maxLength={120} onChange={(event) => setForm({ ...form, description: event.target.value })} value={form.description} /></label>
        <button className="primary-button" type="submit">Criar cupom</button>
      </form>

      <h3>Seus cupons</h3>
      {list.data && list.data.length === 0 ? <Empty>Nenhum cupom ainda. Crie o primeiro acima e divulgue o código para os clientes.</Empty> : null}
      <table className="admin-table">
        <tbody>
          {list.data?.map((coupon) => (
            <tr key={coupon.id}>
              <td><strong>{coupon.code}</strong><br /><small>{coupon.description}</small></td>
              <td>{discountLabel(coupon)}</td>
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
