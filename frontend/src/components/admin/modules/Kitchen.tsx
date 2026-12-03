"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import { armarSineta, tocarSineta } from "@/lib/sineta";
import { prepLabels, type AdminOrder, type ItemPrepStatus, type OrderItem, type OrderStatus, type PrepStation } from "@/lib/types";
import { originLabels, originOf } from "../OrdersBoard";
import { useAdmin } from "../AdminContext";
import { KitchenCamera } from "./KitchenCamera";

const columns: Array<{ id: string; status: OrderStatus; title: string; action: string; next: (order: AdminOrder) => OrderStatus }> = [
  { id: "new", status: "Pending", title: "Novos", action: "Aceitar", next: () => "Confirmed" },
  { id: "queue", status: "Confirmed", title: "Na fila", action: "Começar", next: () => "Preparing" },
  { id: "kitchen", status: "Preparing", title: "Em preparo", action: "Tudo pronto", next: () => "Ready" },
  { id: "ready", status: "Ready", title: "Prontos", action: "Saiu", next: (order) => (order.fulfillmentType === "Delivery" ? "OutForDelivery" : "Delivered") },
];

/** Minutes after which a waiting order turns red; yellow starts at 60% of it. Each screen keeps its own choice. */
const LATE_CHOICES = [15, 20, 25, 35, 45, 60];
const LATE_KEY = "tnr:kitchen-late";

/** An order open for longer than this was forgotten: it leaves the screen so it does not hide today's work. */
const STALE_HOURS = 12;

/** How long a ticket that has just arrived keeps blinking. */
const FRESH_MS = 20000;

const stationNames: Record<PrepStation, string> = { Kitchen: "🔥 Cozinha", Grill: "🥩 Chapa", Bar: "🥤 Bar" };

function enteredAt(order: AdminOrder, status: OrderStatus) {
  const entry = [...(order.statusHistory ?? [])].reverse().find((item) => item.toStatus === status);
  return entry ? new Date(entry.changedAt).getTime() : null;
}

/** "fila 4 min · preparo 11 min": where the time of this order went. */
function stages(order: AdminOrder, now: number) {
  const confirmed = enteredAt(order, "Confirmed");
  const cooking = enteredAt(order, "Preparing");
  const ready = enteredAt(order, "Ready");
  const span = (from: number | null, to: number) => (from === null ? null : Math.max(0, Math.floor((to - from) / 60000)));
  const queue = span(confirmed, cooking ?? ready ?? now);
  const prep = span(cooking, ready ?? now);
  const waiting = span(ready, now);

  return [
    queue === null ? null : `fila ${clock(queue)}`,
    prep === null ? null : `preparo ${clock(prep)}`,
    order.status === "Ready" && waiting !== null ? `esperando saída ${clock(waiting)}` : null,
  ].filter(Boolean).join(" · ");
}

function nextStep(item: OrderItem): ItemPrepStatus | null {
  const steps: ItemPrepStatus[] = item.station === "Bar" ? ["Received", "Preparing", "Ready"] : ["Received", "Queued", "Preparing", "Finishing", "Ready"];
  const index = steps.indexOf(item.prepStatus ?? "Received");
  const next = index < 0 ? null : steps[index + 1] ?? null;
  return next === "Queued" ? "Preparing" : next;
}

function clock(minutes: number) {
  return minutes < 60 ? `${minutes} min` : `${Math.floor(minutes / 60)}h${String(minutes % 60).padStart(2, "0")}`;
}

export function Kitchen({
  orders,
  error,
  onAdvance,
  onAdvanceItem,
  onPhoto,
  canManage = false,
}: {
  canManage?: boolean;
  orders: AdminOrder[];
  error: string | null;
  onAdvance: (orderId: string, status: OrderStatus, reason: string | null) => Promise<void>;
  onAdvanceItem?: (orderId: string, itemId: string, status: ItemPrepStatus) => Promise<void>;
  onPhoto?: (orderId: string, file: File) => Promise<void>;
}) {
  const { http, establishmentId } = useAdmin();
  const [busyId, setBusyId] = useState<string | null>(null);
  const [now, setNow] = useState(() => Date.now());
  const [station, setStation] = useState<"all" | PrepStation>("all");
  const [tv, setTv] = useState(false);
  const [sound, setSound] = useState(false);
  const [lateAfter, setLateAfter] = useState(25);
  const [fresh, setFresh] = useState<ReadonlySet<string>>(new Set());
  const seen = useRef<Set<string> | null>(null);
  const warnAfter = Math.round(lateAfter * 0.6);

  useEffect(() => {
    const saved = Number(window.localStorage.getItem(LATE_KEY));
    if (LATE_CHOICES.includes(saved)) setLateAfter(saved);
    const timer = window.setInterval(() => setNow(Date.now()), 10000);
    return () => window.clearInterval(timer);
  }, []);

  // A new ticket blinks for a few seconds so it is seen across the room.
  useEffect(() => {
    if (orders.length === 0) return;
    const incoming = orders.filter((order) => order.status === "Pending" || order.status === "Confirmed").map((order) => order.id);
    const arrived = seen.current ? incoming.filter((id) => !seen.current!.has(id)) : [];
    seen.current = new Set([...(seen.current ?? []), ...orders.map((order) => order.id)]);
    if (arrived.length === 0) return;
    setFresh((current) => new Set([...current, ...arrived]));
    window.setTimeout(() => setFresh((current) => new Set([...current].filter((id) => !arrived.includes(id)))), FRESH_MS);
  }, [orders]);

  // TV mode takes the whole screen and keeps it awake while the kitchen is open.
  useEffect(() => {
    document.body.classList.toggle("kitchen-tv", tv);
    if (!tv) return () => document.body.classList.remove("kitchen-tv");

    let lock: { release: () => Promise<void> } | null = null;
    const wakeable = navigator as Navigator & { wakeLock?: { request: (type: "screen") => Promise<{ release: () => Promise<void> }> } };
    const stayAwake = () => {
      if (document.visibilityState === "visible") {
        wakeable.wakeLock?.request("screen").then((value) => { lock = value; }).catch(() => undefined);
      }
    };
    const leftFullScreen = () => { if (!document.fullscreenElement) setTv(false); };

    document.documentElement.requestFullscreen?.().catch(() => undefined);
    stayAwake();
    document.addEventListener("visibilitychange", stayAwake);
    document.addEventListener("fullscreenchange", leftFullScreen);

    return () => {
      document.body.classList.remove("kitchen-tv");
      document.removeEventListener("visibilitychange", stayAwake);
      document.removeEventListener("fullscreenchange", leftFullScreen);
      void lock?.release().catch(() => undefined);
      if (document.fullscreenElement) void document.exitFullscreen().catch(() => undefined);
    };
  }, [tv]);

  function turnSoundOn() {
    armarSineta();
    tocarSineta();
    setSound(true);
  }

  async function run(id: string, action: () => Promise<void>) {
    setBusyId(id);
    try {
      await action();
    } catch {
      // A mensagem aparece pela prop error.
    } finally {
      setBusyId(null);
    }
  }

  const ofStation = (item: OrderItem) => station === "all" || (item.station ?? "Kitchen") === station;
  const [showStale, setShowStale] = useState(false);
  const active = orders.filter((order) => columns.some((column) => column.status === order.status) && order.items.some(ofStation));
  const isStale = (order: AdminOrder) => now - new Date(order.scheduledFor ?? order.confirmedAt ?? order.createdAt).getTime() > STALE_HOURS * 3600000;
  const staleCount = active.filter(isStale).length;
  const open = active.filter((order) => isStale(order) === showStale);
  const waited = (order: AdminOrder) => Math.max(0, Math.floor((now - new Date(order.confirmedAt ?? order.createdAt).getTime()) / 60000));

  const kpis = useMemo(() => {
    const running = open.filter((order) => order.status !== "Pending" && order.status !== "Ready");
    const times = running.map(waited);
    const today = new Date(now).toDateString();
    const cooked = orders
      .filter((order) => order.confirmedAt && order.readyAt && new Date(order.readyAt).toDateString() === today)
      .map((order) => Math.max(0, Math.round((new Date(order.readyAt!).getTime() - new Date(order.confirmedAt!).getTime()) / 60000)));
    return {
      done: cooked.length,
      prep: cooked.length ? Math.round(cooked.reduce((a, b) => a + b, 0) / cooked.length) : 0,
      queue: open.filter((order) => order.status === "Confirmed").length,
      cooking: open.filter((order) => order.status === "Preparing").length,
      items: open.flatMap((order) => order.items.filter(ofStation)).filter((item) => (item.prepStatus ?? "Received") !== "Ready" && item.prepStatus !== "Delivered").reduce((sum, item) => sum + item.quantity, 0),
      average: times.length ? Math.round(times.reduce((a, b) => a + b, 0) / times.length) : 0,
      late: running.filter((order) => !order.scheduledFor && waited(order) > lateAfter).length,
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open, now, station, lateAfter]);

  return (
    <section className={`kitchen2 ${tv ? "is-tv" : ""}`}>
      <div className="kitchen-head">
        <div className="kpi-strip">
          <div className="kpi"><small>Na fila</small><strong>{kpis.queue}</strong></div>
          <div className="kpi"><small>Em preparo</small><strong>{kpis.cooking}</strong></div>
          <div className="kpi"><small>Itens a fazer</small><strong>{kpis.items}</strong></div>
          <div className="kpi"><small>Espera média</small><strong>{clock(kpis.average)}</strong></div>
          <div className={`kpi ${kpis.late ? "is-alert" : ""}`}><small>Atrasados (+{lateAfter} min)</small><strong>{kpis.late}</strong></div>
          <div className="kpi"><small>Preparo médio hoje ({kpis.done})</small><strong>{kpis.done ? clock(kpis.prep) : "-"}</strong></div>
        </div>
        <div className="kitchen-tools">
          <div className="dt-filters" role="group" aria-label="Setor">
            {(["all", "Kitchen", "Grill", "Bar"] as const)
              .filter((value) => value !== "Grill" || station === "Grill" || orders.some((order) => order.items.some((item) => item.station === "Grill")))
              .map((value) => (
              <button className={station === value ? "is-active" : ""} key={value} onClick={() => setStation(value)} type="button">
                {value === "all" ? "Todos os setores" : stationNames[value]}
              </button>
            ))}
          </div>
          <label className="kitchen-late">
            Atraso após
            <select
              onChange={(event) => { setLateAfter(Number(event.target.value)); window.localStorage.setItem(LATE_KEY, event.target.value); }}
              value={lateAfter}
            >
              {LATE_CHOICES.map((value) => <option key={value} value={value}>{value} min</option>)}
            </select>
          </label>
          <button className="secondary-button" onClick={turnSoundOn} type="button">{sound ? "🔔 Som ligado · testar" : "🔕 Ligar som"}</button>
          <button className="secondary-button" onClick={() => setTv((value) => !value)} type="button">{tv ? "Sair da tela cheia" : "Tela cheia (TV)"}</button>
        </div>
      </div>
      {error ? <p className="form-error">{error}</p> : null}
      {http && establishmentId ? <KitchenCamera canManage={canManage} establishmentId={establishmentId} http={http} /> : null}
      {staleCount > 0 || showStale ? (
        <p className="kitchen-stale">
          {showStale ? `Mostrando só os pedidos abertos há mais de ${STALE_HOURS} h.` : `${staleCount} pedido(s) abertos há mais de ${STALE_HOURS} h ficaram fora da tela. Finalize ou cancele cada um.`}{" "}
          <button className="secondary-button" onClick={() => setShowStale((value) => !value)} type="button">{showStale ? "Voltar aos pedidos de hoje" : "Ver antigos"}</button>
        </p>
      ) : null}

      <div className="board-columns kitchen-columns">
        {columns.map((column) => {
          const list = open
            .filter((order) => order.status === column.status)
            .sort((a, b) => (a.scheduledFor ?? a.confirmedAt ?? a.createdAt).localeCompare(b.scheduledFor ?? b.confirmedAt ?? b.createdAt));

          return (
            <div className={`board-column column-${column.id}`} key={column.id}>
              <header>
                <span>{column.title}</span>
                <b>{list.length}</b>
              </header>
              <div className="board-list">
                {list.length === 0 ? <p className="board-empty">Nada aqui</p> : null}
                {list.map((order) => {
                  const kind = originOf(order);
                  const minutes = waited(order);
                  const heat = order.scheduledFor || order.status === "Ready" ? "" : minutes > lateAfter ? "is-late" : minutes > warnAfter ? "is-warm" : "";
                  const items = order.items.filter(ofStation);
                  const done = items.filter((item) => item.prepStatus === "Ready" || item.prepStatus === "Delivered").length;
                  const canMove = onAdvanceItem && (order.status === "Confirmed" || order.status === "Preparing");

                  return (
                    <article className={`ticket kitchen-ticket origin-${kind} ${heat} ${fresh.has(order.id) ? "is-fresh" : ""}`} key={order.id}>
                      <div className="ticket-top">
                        <span className={`origin-tag origin-${kind}`}>{originLabels[kind]}</span>
                        <span className="ticket-code">#{order.code.slice(-6)}</span>
                        <span className={`kitchen-timer ${heat}`}>{order.scheduledFor && order.status === "Pending" ? `⏰ ${new Date(order.scheduledFor).toLocaleTimeString("pt-BR", { hour: "2-digit", minute: "2-digit" })}` : clock(minutes)}</span>
                      </div>
                      <div className="ticket-who">
                        <strong>{order.tableLabel ? `Mesa ${order.tableLabel}` : order.customerName}</strong>
                        <span>
                          {order.fulfillmentType === "Delivery" ? "🛵 Entrega" : order.tableLabel ? "🍽️ Mesa ZEST" : "🛍️ Retirada"}
                        </span>
                      </div>
                      {stages(order, now) ? <p className="kitchen-stages">{stages(order, now)}</p> : null}
                      <ul className="kitchen-items">
                        {items.map((item) => {
                          const next = nextStep(item);
                          const state = (item.prepStatus ?? "Received").toLowerCase();
                          return (
                            <li key={item.id}>
                              <button
                                className={`kitchen-line prep-${state}`}
                                disabled={!canMove || !next || busyId === order.id}
                                onClick={() => next && onAdvanceItem && void run(order.id, () => onAdvanceItem(order.id, item.id, next))}
                                type="button"
                              >
                                <b className="kitchen-qty">{item.quantity}</b>
                                <span className="kitchen-name">
                                  {item.name}
                                  {item.options.length > 0 ? <small>{item.options.map((option) => option.name).join(" · ")}</small> : null}
                                  {item.notes ? <small className="kitchen-note">⚠ {item.notes}</small> : null}
                                </span>
                                <span className={`kitchen-step prep-${state}`}>
                                  {item.station === "Bar" ? "🥤 " : item.station === "Grill" ? "🥩 " : ""}
                                  {prepLabels[item.station ?? "Kitchen"][item.prepStatus ?? "Received"]}
                                </span>
                              </button>
                            </li>
                          );
                        })}
                      </ul>
                      {order.notes ? <p className="kitchen-order-note">📝 {order.notes}</p> : null}
                      {items.length > 0 && column.id === "kitchen" ? (
                        <div className="ticket-progress" title={`${done} de ${items.length} prontos`}>
                          <i style={{ width: `${(done / items.length) * 100}%` }} />
                        </div>
                      ) : null}
                      {onPhoto && (order.status === "Preparing" || order.status === "Ready") ? (
                        <label className="ticket-photo">
                          {order.readyPhotoId ? "📷 Foto enviada · trocar" : "📷 Foto do pedido pronto"}
                          <input
                            accept="image/*"
                            capture="environment"
                            hidden
                            onChange={(event) => {
                              const file = event.target.files?.[0];
                              event.target.value = "";
                              if (file) void run(order.id, () => onPhoto(order.id, file));
                            }}
                            type="file"
                          />
                        </label>
                      ) : null}
                      <button className={`ticket-action ${column.id === "kitchen" ? "is-main" : ""}`} disabled={busyId === order.id} onClick={() => void run(order.id, () => onAdvance(order.id, column.next(order), null))} type="button">
                        {column.action} →
                      </button>
                    </article>
                  );
                })}
              </div>
            </div>
          );
        })}
      </div>
    </section>
  );
}
