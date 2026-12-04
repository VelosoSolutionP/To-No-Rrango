"use client";

import { type FormEvent, useState } from "react";
import { formatDateTime, type AdminHttp } from "@/lib/admin-api";
import { confirmDialog } from "../Dialog";
import { StatusChip } from "../DataTable";
import { ErrorMessage, messageOf, text, useAction, useLoad } from "./shared";

interface Contact {
  name: string;
  email: string | null;
  phone: string | null;
  softwareName: string | null;
  monthlyDelivery: boolean;
  deliveryDay: number;
  link: string;
  lastPeriod: string | null;
  lastSentAt: string | null;
  lastSentBy: string | null;
  lastError: string | null;
}

interface Month {
  year: number;
  month: number;
}

interface AccountingData {
  contact: Contact | null;
  months: Month[];
  emailConfigured: boolean;
}

interface Saved {
  accounting: AccountingData;
  invite: { code: string; link: { invitedEmail: string; inviteEmailedAt: string | null } } | null;
}

interface Sent {
  sent: boolean;
  channels: string;
  text: string;
  phone: string | null;
  problem: string | null;
}

const SYSTEMS = ["Domínio", "Alterdata", "Questor", "Contmatic", "SCI", "Fortes", "Não sei"];

const label = (item: Month) => `${String(item.month).padStart(2, "0")}/${item.year}`;
const periodLabel = (period: string) => period.split("-").reverse().join("/");
const whatsAppUrl = (phone: string, message: string) => `https://wa.me/${phone.length <= 11 ? `55${phone}` : phone}?text=${encodeURIComponent(message)}`;

/** Who does the books, and the monthly closing that goes to them. Works for any tax regime. */
export function Accounting({ establishmentId, http }: { establishmentId: string; http: AdminHttp }) {
  const base = `/establishments/${establishmentId}/accounting`;
  const state = useLoad(() => http.get<AccountingData>(base), [base]);
  const action = useAction(() => state.reload());
  const [invite, setInvite] = useState<Saved["invite"]>(null);
  const [sent, setSent] = useState<Sent | null>(null);
  const [month, setMonth] = useState(0);
  const [downloadError, setDownloadError] = useState<string | null>(null);
  const contact = state.data?.contact ?? null;
  const months = state.data?.months ?? [];

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const values = new FormData(event.currentTarget);
    setSent(null);
    await action.run(async () => {
      const saved = await http.put<Saved>(base, {
        name: String(values.get("name") ?? ""),
        email: text(values, "email"),
        phone: text(values, "phone"),
        softwareName: text(values, "software"),
        monthlyDelivery: values.get("monthly") === "on",
        deliveryDay: Number(values.get("day") ?? 5),
      });
      setInvite(saved.invite);
    });
  }

  async function send() {
    setSent(null);
    await action.run(async () => setSent(await http.post<Sent>(`${base}/send`)));
  }

  async function rotate() {
    if (await confirmDialog({ title: "Trocar o link?", message: "O link antigo para de abrir na hora. Mande o novo para a contabilidade.", confirmLabel: "Trocar" })) {
      await action.run(() => http.post(`${base}/link`));
    }
  }

  async function download() {
    const chosen = months[month];
    setDownloadError(null);

    try {
      const url = URL.createObjectURL(await http.file(`${base}/files/${chosen.year}/${chosen.month}`));
      const anchor = document.createElement("a");
      anchor.href = url;
      anchor.download = `fechamento-${chosen.year}-${String(chosen.month).padStart(2, "0")}.zip`;
      anchor.click();
      window.setTimeout(() => URL.revokeObjectURL(url), 5000);
    } catch (reason) {
      setDownloadError(messageOf(reason));
    }
  }

  return (
    <section className="admin-section">
      <article className="card vx-box">
        <div className="vx-panel-title"><h3>Sua contabilidade</h3></div>
        <p className="muted">
          Cadastre uma vez. No dia escolhido, o sistema manda para a contadora o link com as vendas e compras do mês anterior,
          em planilha. Serve para MEI, Simples, Presumido ou Real.
        </p>
        <ErrorMessage message={state.error ?? action.error} />
        {state.data ? (
          <form className="module-form module-form-flat" key={contact?.link ?? "new"} onSubmit={save}>
            <label className="field"><span>Nome da contadora ou do escritório</span><input defaultValue={contact?.name} maxLength={120} name="name" required /></label>
            <label className="field"><span>E-mail</span><input defaultValue={contact?.email ?? ""} maxLength={200} name="email" type="email" /></label>
            <label className="field"><span>WhatsApp com DDD</span><input defaultValue={contact?.phone ?? ""} inputMode="tel" maxLength={20} name="phone" /></label>
            <label className="field"><span>Sistema que ela usa</span><input defaultValue={contact?.softwareName ?? ""} list="accounting-systems" maxLength={60} name="software" placeholder="Pergunte a ela" /></label>
            <datalist id="accounting-systems">{SYSTEMS.map((system) => <option key={system} value={system} />)}</datalist>
            <label className="field"><span>Dia do envio</span><input defaultValue={contact?.deliveryDay ?? 5} max={28} min={1} name="day" type="number" /></label>
            <label className="module-check"><input defaultChecked={contact?.monthlyDelivery ?? false} name="monthly" type="checkbox" /> Mandar sozinho todo mês</label>
            <div><button className="primary-button" disabled={action.busy} type="submit">Salvar</button></div>
          </form>
        ) : null}
        {state.data && !state.data.emailConfigured ? (
          <p className="muted"><StatusChip tone="warn">E-mail desligado</StatusChip> O servidor ainda não envia e-mail. Por enquanto o envio sai pelo WhatsApp da loja ou pelo botão abaixo.</p>
        ) : null}
        {invite ? (
          <div className="zest-key">
            <strong>
              {invite.link.inviteEmailedAt
                ? `Convite do portal enviado para ${invite.link.invitedEmail}.`
                : `Convite do portal criado, mas o e-mail não saiu. Passe o código para ${invite.link.invitedEmail}.`}
            </strong>
            <code>{invite.code}</code>
            <span className="muted">Portal: {typeof window === "undefined" ? "/contador" : `${window.location.origin}/contador`}</span>
          </div>
        ) : null}
      </article>

      {contact ? (
        <article className="card vx-box">
          <div className="vx-panel-title"><h3>Fechamento do mês</h3></div>
          <p className="muted">
            {contact.lastSentAt && contact.lastPeriod
              ? `Último envio: ${periodLabel(contact.lastPeriod)}, em ${formatDateTime(contact.lastSentAt)}, por ${contact.lastSentBy}.`
              : "Nada foi enviado ainda."}
          </p>
          {contact.lastError ? <p><StatusChip tone="warn">Não saiu</StatusChip> {contact.lastError}</p> : null}
          <div className="fx-actions">
            <button className="primary-button" disabled={action.busy} onClick={() => void send()} type="button">Mandar o mês passado agora</button>
            <select aria-label="Mês" onChange={(event) => setMonth(Number(event.target.value))} value={month}>
              {months.map((item, index) => <option key={label(item)} value={index}>{label(item)}</option>)}
            </select>
            <button className="secondary-button" onClick={() => void download()} type="button">Baixar</button>
          </div>
          <ErrorMessage message={downloadError} />
          {sent ? (
            <div className="zest-key">
              <strong>{sent.sent ? `Colocado para envio por ${sent.channels}.` : "Nada saiu sozinho."}{sent.problem ? ` Atenção: ${sent.problem}.` : ""}</strong>
              <div className="fx-actions">
                {sent.phone ? <a className="secondary-button" href={whatsAppUrl(sent.phone, sent.text)} rel="noreferrer" target="_blank">Abrir no meu WhatsApp</a> : null}
                <button className="secondary-button" onClick={() => void navigator.clipboard?.writeText(sent.text)} type="button">Copiar mensagem</button>
              </div>
            </div>
          ) : null}
          <p className="muted">Link da contadora (quem tiver o link vê as vendas da loja; não vai nome, telefone nem endereço de cliente):</p>
          <p><a href={contact.link} rel="noreferrer" target="_blank">{contact.link}</a></p>
          <div className="fx-actions">
            <button className="secondary-button" onClick={() => void navigator.clipboard?.writeText(contact.link)} type="button">Copiar link</button>
            <button className="secondary-button" disabled={action.busy} onClick={() => void rotate()} type="button">Trocar link</button>
          </div>
        </article>
      ) : null}
    </section>
  );
}

/** Reminder on the first screen while the store has not said who does its books. */
export function AccountingReminder({ establishmentId, http, onOpen }: { establishmentId: string; http: AdminHttp; onOpen: () => void }) {
  const state = useLoad(() => http.get<AccountingData>(`/establishments/${establishmentId}/accounting`), [establishmentId]);

  if (!state.data || state.data.contact) return null;

  return (
    <article className="card quote-savings">
      <div className="quote-savings-head">
        <div>
          <p className="eyebrow">Falta um passo</p>
          <strong>Quem é a sua contadora?</strong>
          <p className="muted">Cadastre uma vez e o fechamento do mês passa a ir sozinho.</p>
        </div>
        <button className="secondary-button" onClick={onOpen} type="button">Cadastrar</button>
      </div>
    </article>
  );
}
