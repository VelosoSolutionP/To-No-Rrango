"use client";

import { useEffect, useMemo, useState } from "react";
import { api, formatBRL } from "@/lib/api";
import { cartLineTotal, cartSubtotal, type CartLine } from "@/lib/cart";
import type {
  CreateOrderRequest,
  DeliveryAddress,
  CheckoutOptions,
  Establishment,
  FulfillmentType,
  OrderTracking,
  PaymentMethod,
  TimeEstimate,
} from "@/lib/types";

interface CheckoutModalProps {
  establishment: Establishment;
  lines: CartLine[];
  onClose: () => void;
  onSuccess: (order: OrderTracking) => void;
  /** Set when the customer opened the menu from a table QR Code. */
  tableLabel?: string | null;
}

const fulfillmentLabels: Record<FulfillmentType, string> = {
  Delivery: "Entrega",
  Pickup: "Retirada",
  DineIn: "Consumo no local",
};

const handOver: Record<FulfillmentType, string> = {
  Delivery: "na entrega",
  Pickup: "na retirada",
  DineIn: "no balcão",
};

/** Pix only shows a QR code right away when the store has Mercado Pago on; otherwise it is paid in person. */
function paymentLabel(option: PaymentMethod, fulfillment: FulfillmentType, pixOnline: boolean): string {
  switch (option) {
    case "Pix":
      return pixOnline ? "Pix (QR Code agora)" : `Pix ${handOver[fulfillment]}`;
    case "Cash":
      return "Dinheiro";
    case "CardOnDelivery":
      return `Cartão ${handOver[fulfillment]}`;
    default:
      return "Cartão online";
  }
}

function firstFulfillment(establishment: Establishment): FulfillmentType {
  if (establishment.isDeliveryEnabled) return "Delivery";
  if (establishment.isPickupEnabled) return "Pickup";
  return "DineIn";
}

export function CheckoutModal({ establishment, lines, onClose, onSuccess, tableLabel = null }: CheckoutModalProps) {
  const [fulfillmentType, setFulfillmentType] = useState<FulfillmentType>(() =>
    tableLabel ? "DineIn" : firstFulfillment(establishment),
  );
  const [paymentMethod, setPaymentMethod] = useState<PaymentMethod>("Pix");
  const [customerName, setCustomerName] = useState("");
  const [customerPhone, setCustomerPhone] = useState("");
  const [notes, setNotes] = useState("");
  const [address, setAddress] = useState<DeliveryAddress>({
    street: "",
    number: "",
    complement: null,
    district: "",
    city: establishment.city ?? "",
    state: establishment.state ?? "",
    postalCode: establishment.postalCode ?? "",
  });
  const [idempotencyKey, setIdempotencyKey] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);
  const [options, setOptions] = useState<CheckoutOptions | null>(null);
  const [zoneFee, setZoneFee] = useState<number | null>(null);
  const [zoneError, setZoneError] = useState<string | null>(null);
  const [couponInput, setCouponInput] = useState("");
  const [coupon, setCoupon] = useState<{ code: string; discountInCents: number; freeDelivery: boolean; label: string } | null>(null);
  const [cashback, setCashback] = useState<{ isEnabled: boolean; percent: number } | null>(null);
  const [cashbackStep, setCashbackStep] = useState<"idle" | "code">("idle");
  const [cashbackCode, setCashbackCode] = useState("");
  const [cashbackPass, setCashbackPass] = useState<{ token: string; balanceInCents: number; phone: string } | null>(null);
  const [cashbackMessage, setCashbackMessage] = useState<string | null>(null);
  const [estimates, setEstimates] = useState<{ delivery: TimeEstimate | null; pickup: TimeEstimate | null } | null>(null);
  const [couponMessage, setCouponMessage] = useState<string | null>(null);

  useEffect(() => {
    setIdempotencyKey(crypto.randomUUID());
    api.getCheckoutOptions(establishment.slug).then(setOptions).catch(() => setOptions(null));
    api.getCashbackProgram(establishment.slug).then(setCashback).catch(() => setCashback(null));
  }, [establishment.slug]);

  useEffect(() => {
    const timer = window.setTimeout(() => {
      api.getEstimate(establishment.slug, address.district.trim() || undefined).then(setEstimates).catch(() => setEstimates(null));
    }, 600);

    return () => window.clearTimeout(timer);
  }, [establishment.slug, address.district]);

  async function askCashbackCode() {
    setCashbackMessage(null);
    try {
      await api.requestCashbackCode(establishment.slug, customerPhone.trim());
      setCashbackStep("code");
      setCashbackMessage("Se este número tiver saldo, o código chega no WhatsApp em instantes.");
    } catch (reason) {
      setCashbackMessage(reason instanceof Error ? reason.message : "Não foi possível pedir o código.");
    }
  }

  async function confirmCashbackCode() {
    setCashbackMessage(null);
    try {
      const pass = await api.verifyCashbackCode(establishment.slug, customerPhone.trim(), cashbackCode.trim());
      setCashbackPass({ ...pass, phone: customerPhone.trim() });
      setCashbackStep("idle");
      setCashbackCode("");
    } catch (reason) {
      setCashbackMessage(reason instanceof Error ? reason.message : "Código não confirmado.");
    }
  }

  async function fillFromCep(value: string) {
    if (value.replace(/\D/g, "").length !== 8) {
      return;
    }

    try {
      const found = await api.lookupCep(value);
      setAddress((current) => ({
        ...current,
        street: found.street ?? current.street,
        district: found.district ?? current.district,
        city: found.city || current.city,
        state: found.state || current.state,
      }));

      if (found.district) {
        await quoteDistrict(found.district);
      }
    } catch {
      // O cliente segue preenchendo o endereço manualmente.
    }
  }

  // Carrinho guardado: se o cliente digitar nome e telefone e não finalizar, a loja pode lembrar uma vez.
  // Falhar aqui nunca atrapalha o pedido.
  useEffect(() => {
    if (customerPhone.replace(/\D/g, "").length < 10 || !customerName.trim() || lines.length === 0) {
      return;
    }

    const timer = window.setTimeout(() => {
      api
        .saveCartDraft(establishment.slug, {
          customerName: customerName.trim(),
          customerPhone: customerPhone.trim(),
          items: lines.map((line) => ({
            itemId: line.item.id,
            quantity: line.quantity,
            notes: line.notes || null,
            optionIds: line.options.map((selected) => selected.option.id),
          })),
        })
        .catch(() => undefined);
    }, 1500);

    return () => window.clearTimeout(timer);
  }, [customerName, customerPhone, lines, establishment.slug]);

  async function applyCoupon() {
    setCouponMessage(null);
    try {
      const checked = await api.checkCoupon(establishment.slug, couponInput.trim(), subtotal, customerPhone.trim() || undefined);

      if (checked.freeDelivery && fulfillmentType !== "Delivery") {
        setCoupon(null);
        setCouponMessage("Este cupom é de entrega grátis e vale só para entrega.");
        return;
      }

      setCoupon({ code: checked.code, discountInCents: checked.discountInCents, freeDelivery: checked.freeDelivery, label: checked.label });
      setCouponInput(checked.code);
    } catch (reason) {
      setCoupon(null);
      setCouponMessage(reason instanceof Error ? reason.message : "Não foi possível usar este cupom.");
    }
  }

  async function quoteDistrict(district: string) {
    if (!options?.hasDeliveryZones || !district.trim()) {
      return;
    }

    try {
      const quote = await api.getDeliveryQuote(establishment.slug, district.trim());
      setZoneFee(quote.feeInCents);
      setZoneError(null);
    } catch (quoteError) {
      setZoneFee(null);
      setZoneError(quoteError instanceof Error ? quoteError.message : "Não entregamos neste bairro.");
    }
  }

  const subtotal = cartSubtotal(lines);
  const freeDelivery = Boolean(coupon?.freeDelivery) && fulfillmentType === "Delivery";
  const fullDeliveryFee = fulfillmentType === "Delivery" ? (zoneFee ?? (options?.hasDeliveryZones ? 0 : establishment.deliveryFeeInCents)) : 0;
  const discount = coupon ? Math.min(coupon.discountInCents, subtotal) : 0;
  const deliveryFee = freeDelivery ? 0 : fullDeliveryFee;
  // Trocar o telefone invalida o saldo confirmado. Sempre sobra ao menos R$ 1,00 para pagar.
  const pass = cashbackPass && cashbackPass.phone === customerPhone.trim() ? cashbackPass : null;
  const cashbackUse = pass ? Math.max(0, Math.min(pass.balanceInCents, subtotal - discount - 100)) : 0;
  const total = subtotal - discount - cashbackUse + deliveryFee;
  const estimate = fulfillmentType === "Delivery" ? estimates?.delivery : fulfillmentType === "Pickup" ? estimates?.pickup : null;
  const belowMinimum = subtotal < establishment.minimumOrderInCents;

  const fulfillmentOptions = useMemo(() => {
    const options: FulfillmentType[] = [];
    if (establishment.isDeliveryEnabled) options.push("Delivery");
    if (establishment.isPickupEnabled) options.push("Pickup");
    if (establishment.isDineInEnabled) options.push("DineIn");
    return options;
  }, [establishment]);

  function updateAddress(field: keyof DeliveryAddress, value: string) {
    setAddress((current) => ({ ...current, [field]: value }));
  }

  async function handleSubmit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);

    if (belowMinimum) {
      setError("O pedido ainda não atingiu o valor mínimo.");
      return;
    }

    if (!customerName.trim() || !customerPhone.trim()) {
      setError("Informe seu nome e telefone para acompanhar o pedido.");
      return;
    }

    if (fulfillmentType === "Delivery") {
      if (
        !address.street.trim() ||
        !address.number.trim() ||
        !address.district.trim() ||
        !address.city.trim() ||
        !address.state.trim() ||
        !address.postalCode.trim()
      ) {
        setError("Preencha o endereço completo para entrega.");
        return;
      }
    }

    const request: CreateOrderRequest = {
      customerName: customerName.trim(),
      customerPhone: customerPhone.trim(),
      fulfillmentType,
      paymentMethod,
      tableLabel: tableLabel ?? undefined,
      notes: notes.trim() || null,
      idempotencyKey: idempotencyKey || null,
      couponCode: coupon && (!coupon.freeDelivery || fulfillmentType === "Delivery") ? coupon.code : null,
      cashbackToken: cashbackUse > 0 ? pass?.token : null,
      deliveryAddress:
        fulfillmentType === "Delivery"
          ? {
              ...address,
              street: address.street.trim(),
              number: address.number.trim(),
              complement: address.complement?.trim() || null,
              reference: address.reference?.trim() || null,
              district: address.district.trim(),
              city: address.city.trim(),
              state: address.state.trim(),
              postalCode: address.postalCode.trim(),
            }
          : null,
      items: lines.map((line) => ({
        menuItemId: line.item.id,
        quantity: line.quantity,
        notes: line.notes || null,
        optionIds: line.options.map((selected) => selected.option.id),
      })),
    };

    try {
      setSubmitting(true);
      const order = await api.createOrder(establishment.slug, request);
      onSuccess(order);
    } catch (submitError) {
      setError(submitError instanceof Error ? submitError.message : "Não foi possível criar o pedido.");
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <div className="modal-backdrop" role="presentation" onMouseDown={onClose}>
      <section
        aria-modal="true"
        className="modal checkout-modal"
        role="dialog"
        onMouseDown={(event) => event.stopPropagation()}
      >
        <button aria-label="Fechar" className="modal-close" onClick={onClose} type="button">
          ×
        </button>

        <header>
          <p className="eyebrow">Última etapa</p>
          <h2>Finalizar pedido</h2>
          <p className="muted">Confira os dados e escolha como deseja receber.</p>
        </header>

        <form className="checkout-form" onSubmit={handleSubmit}>
          {tableLabel ? (
            <p className="table-banner">🍽️ Pedido da <strong>mesa {tableLabel}</strong>: vai direto para a cozinha e chega na sua mesa.</p>
          ) : null}
          <fieldset className="choice-group" hidden={Boolean(tableLabel)}>
            <legend>Como você quer receber?</legend>
            <div className="choice-grid">
              {fulfillmentOptions.map((option) => (
                <label
                  className={`choice-card ${fulfillmentType === option ? "is-selected" : ""}`}
                  key={option}
                >
                  <input
                    checked={fulfillmentType === option}
                    name="fulfillmentType"
                    onChange={() => setFulfillmentType(option)}
                    type="radio"
                  />
                  <strong>{fulfillmentLabels[option]}</strong>
                  <span>
                    {option === "Delivery"
                      ? options?.hasDeliveryZones
                        ? "Taxa por bairro"
                        : formatBRL(establishment.deliveryFeeInCents)
                      : option === "Pickup"
                        ? "Sem taxa"
                        : "No estabelecimento"}
                  </span>
                </label>
              ))}
            </div>
          </fieldset>

          <div className="form-grid">
            <label className="field">
              <span>Seu nome *</span>
              <input
                autoComplete="name"
                maxLength={120}
                onChange={(event) => setCustomerName(event.target.value)}
                placeholder="Como podemos chamar você?"
                value={customerName}
              />
            </label>
            <label className="field">
              <span>WhatsApp *</span>
              <input
                autoComplete="tel"
                inputMode="tel"
                maxLength={30}
                onChange={(event) => setCustomerPhone(event.target.value)}
                placeholder="(11) 99999-9999"
                value={customerPhone}
              />
              <small className="muted">Se você não finalizar, a loja pode te lembrar uma vez pelo WhatsApp.</small>
            </label>
          </div>

          {fulfillmentType === "Delivery" ? (
            <div className="address-box">
              <h3>Endereço de entrega</h3>
              <div className="form-grid form-grid-address">
                <label className="field field-wide">
                  <span>Rua *</span>
                  <input
                    autoComplete="address-line1"
                    maxLength={200}
                    onChange={(event) => updateAddress("street", event.target.value)}
                    value={address.street}
                  />
                </label>
                <label className="field">
                  <span>Número *</span>
                  <input
                    maxLength={20}
                    onChange={(event) => updateAddress("number", event.target.value)}
                    value={address.number}
                  />
                </label>
                <label className="field">
                  <span>Complemento</span>
                  <input
                    maxLength={100}
                    onChange={(event) => updateAddress("complement", event.target.value)}
                    value={address.complement ?? ""}
                  />
                </label>
                <label className="field">
                  <span>Ponto de referência</span>
                  <input
                    maxLength={150}
                    onChange={(event) => updateAddress("reference", event.target.value)}
                    placeholder="Ex.: portão azul, ao lado da padaria"
                    value={address.reference ?? ""}
                  />
                </label>
                <label className="field">
                  <span>Bairro *</span>
                  <input
                    maxLength={80}
                    onBlur={(event) => quoteDistrict(event.target.value)}
                    onChange={(event) => updateAddress("district", event.target.value)}
                    value={address.district}
                  />
                </label>
                <label className="field">
                  <span>Cidade *</span>
                  <input
                    autoComplete="address-level2"
                    maxLength={80}
                    onChange={(event) => updateAddress("city", event.target.value)}
                    value={address.city}
                  />
                </label>
                <label className="field">
                  <span>UF *</span>
                  <input
                    maxLength={2}
                    onChange={(event) => updateAddress("state", event.target.value.toUpperCase())}
                    value={address.state}
                  />
                </label>
                <label className="field">
                  <span>CEP *</span>
                  <input
                    autoComplete="postal-code"
                    maxLength={10}
                    onBlur={(event) => fillFromCep(event.target.value)}
                    onChange={(event) => updateAddress("postalCode", event.target.value)}
                    value={address.postalCode}
                  />
                </label>
              </div>
            </div>
          ) : null}

          <fieldset className="choice-group">
            <legend>Forma de pagamento</legend>
            <div className="choice-grid choice-grid-payment">
              {(
                [...(["Pix", "Cash", "CardOnDelivery"] as PaymentMethod[]), ...(options?.cardOnline ? (["Online"] as PaymentMethod[]) : [])]
              ).map((option) => (
                <label
                  className={`choice-card ${paymentMethod === option ? "is-selected" : ""}`}
                  key={option}
                >
                  <input
                    checked={paymentMethod === option}
                    name="paymentMethod"
                    onChange={() => setPaymentMethod(option)}
                    type="radio"
                  />
                  <strong>{paymentLabel(option, fulfillmentType, Boolean(options?.pixOnline))}</strong>
                </label>
              ))}
            </div>
            {paymentMethod === "Pix" && options && !options.pixOnline ? (
              <p className="muted">Esta loja ainda não gera Pix pelo site: o pagamento é feito {handOver[fulfillmentType]}.</p>
            ) : null}
          </fieldset>

          <label className="field">
            <span>Observações do pedido</span>
            <textarea
              maxLength={500}
              onChange={(event) => setNotes(event.target.value)}
              placeholder="Alguma observação geral?"
              rows={2}
              value={notes}
            />
          </label>

          <div className="checkout-summary">
            {lines.map((line) => (
              <div className="summary-row" key={line.key}>
                <span>
                  {line.quantity}× {line.item.name}
                </span>
                <strong>{formatBRL(cartLineTotal(line))}</strong>
              </div>
            ))}
            <div className="summary-row">
              <span>Subtotal</span>
              <strong>{formatBRL(subtotal)}</strong>
            </div>
            {discount > 0 ? (
              <div className="summary-row">
                <span>Cupom {coupon?.code}</span>
                <strong>- {formatBRL(discount)}</strong>
              </div>
            ) : null}
            {cashbackUse > 0 ? (
              <div className="summary-row">
                <span>Seu cashback</span>
                <strong>- {formatBRL(cashbackUse)}</strong>
              </div>
            ) : null}
            {freeDelivery ? (
              <div className="summary-row">
                <span>Entrega</span>
                <strong>grátis</strong>
              </div>
            ) : null}
            {deliveryFee > 0 ? (
              <div className="summary-row">
                <span>Entrega</span>
                <strong>{formatBRL(deliveryFee)}</strong>
              </div>
            ) : null}
            <div className="summary-row summary-total">
              <span>Total</span>
              <strong>{formatBRL(total)}</strong>
            </div>
          </div>

          <div className="coupon-box">
            <input
              aria-label="Cupom de desconto"
              onChange={(event) => { setCouponInput(event.target.value); setCoupon(null); }}
              placeholder="Tem um cupom? Digite aqui"
              value={couponInput}
            />
            <button className="button secondary" disabled={!couponInput.trim()} onClick={applyCoupon} type="button">Aplicar</button>
          </div>
          {coupon ? (
            <p className="muted">{coupon.label} aplicado: {coupon.freeDelivery ? "a entrega sai grátis." : `você economiza ${formatBRL(discount)}.`}</p>
          ) : null}
          {couponMessage ? <p className="form-error">{couponMessage}</p> : null}

          {cashback?.isEnabled ? (
            <div className="cashback-box">
              <p className="muted">💰 Este pedido devolve {cashback.percent}% em saldo para o próximo.</p>
              {pass ? (
                <p className="muted">Saldo confirmado: {formatBRL(pass.balanceInCents)}. Usando {formatBRL(cashbackUse)} neste pedido.</p>
              ) : cashbackStep === "code" ? (
                <div className="coupon-box">
                  <input aria-label="Código do cashback" inputMode="numeric" maxLength={6} onChange={(event) => setCashbackCode(event.target.value)} placeholder="Código de 6 números" value={cashbackCode} />
                  <button className="button secondary" disabled={cashbackCode.trim().length !== 6} onClick={confirmCashbackCode} type="button">Confirmar</button>
                </div>
              ) : (
                <button className="button secondary" disabled={customerPhone.replace(/\D/g, "").length < 10} onClick={askCashbackCode} type="button">Usar meu saldo</button>
              )}
              {cashbackMessage ? <p className="muted">{cashbackMessage}</p> : null}
            </div>
          ) : null}

          {estimate ? (
            <p className="muted">🕒 Previsão {fulfillmentType === "Delivery" ? "de entrega" : "para retirar"}: {estimate.minMinutes} a {estimate.maxMinutes} min.</p>
          ) : null}

          {zoneError && fulfillmentType === "Delivery" ? <p className="form-error">{zoneError}</p> : null}
          {error ? <p className="form-error">{error}</p> : null}

          <button className="primary-button primary-button-full" disabled={submitting} type="submit">
            {submitting ? "Enviando pedido..." : `Confirmar pedido · ${formatBRL(total)}`}
          </button>
        </form>
      </section>
    </div>
  );
}
