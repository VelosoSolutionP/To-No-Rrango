import { formatBRL, formatDateTime } from "@/lib/admin-api";
import type { AdminOrder } from "@/lib/types";

const escape = (value: string | null | undefined) =>
  (value ?? "").replace(/[&<>"']/g, (char) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[char] ?? char);

/** Comanda não fiscal (80mm) para a loja imprimir: o que preparar, para onde levar e quanto cobrar. */
export function printComanda(order: AdminOrder, paymentLabel: string, receivingLabel: string, storeName?: string) {
  const address = order.deliveryAddress;
  const lines = order.items
    .map((item) => {
      const extras = [item.options.map((option) => option.name).join(", "), item.notes ? `"${item.notes}"` : ""].filter(Boolean).join(" · ");
      return `<div class="row"><span>${item.quantity}× ${escape(item.name)}</span><span>${formatBRL(item.totalInCents)}</span></div>${extras ? `<small>${escape(extras)}</small>` : ""}`;
    })
    .join("");
  const paid = order.paymentStatus === "Paid" ? "PAGO" : `A RECEBER: ${formatBRL(order.totalInCents)}`;
  const html = `<!doctype html><html><head><meta charset="utf-8"><title>Comanda ${escape(order.code.slice(-8))}</title>
<style>@page{size:80mm auto;margin:3mm}body{font:13px/1.35 monospace;width:74mm;margin:0}h1{font-size:16px;margin:0 0 2px;text-align:center}
small{display:block;color:#222;margin:0 0 4px 8px}.row{display:flex;justify-content:space-between;gap:8px}hr{border:0;border-top:1px dashed #000;margin:6px 0}
.big{font-size:15px;font-weight:bold}.center{text-align:center}</style></head><body>
<h1>${escape(storeName ?? "Pedido")}</h1><div class="center">Comanda #${escape(order.code.slice(-8))} · ${formatDateTime(order.createdAt)}</div><div class="center">DOCUMENTO NÃO FISCAL</div><hr>
<div class="big">${escape(order.customerName)}</div><div>${escape(order.customerPhone)}</div><div>${escape(receivingLabel)}</div>
${address ? `<div>${escape(address.street)}, ${escape(address.number)}${address.complement ? ` · ${escape(address.complement)}` : ""} — ${escape(address.district)}</div>` : ""}
${order.deliveryReference ? `<div>Ref.: ${escape(order.deliveryReference)}</div>` : ""}<hr>${lines}<hr>
${order.deliveryFeeInCents ? `<div class="row"><span>Entrega</span><span>${formatBRL(order.deliveryFeeInCents)}</span></div>` : ""}
${order.discountInCents ? `<div class="row"><span>Desconto</span><span>− ${formatBRL(order.discountInCents)}</span></div>` : ""}
<div class="row big"><span>Total</span><span>${formatBRL(order.totalInCents)}</span></div><div>${escape(paymentLabel)} · ${paid}</div>
${order.notes ? `<hr><div>Obs.: ${escape(order.notes)}</div>` : ""}</body></html>`;
  const popup = window.open("", "_blank", "width=380,height=640");

  if (!popup) {
    return;
  }

  popup.document.write(html);
  popup.document.close();
  popup.focus();
  popup.print();
}
