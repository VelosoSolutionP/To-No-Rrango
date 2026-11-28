#!/usr/bin/env python3
"""Cliente-robô de teste do vendedor do WhatsApp (ZEST) do To-No-Rango.

Conversa com o fluxo de venda real pelo endpoint de simulação do painel (não cria pedido) e confere:
o robô pede, escolhe item/opções, informa endereço, e o vendedor tem de oferecer Pix no WhatsApp,
resumir o pedido e fechar. Uso:  ADMIN_KEY=... TENANT_ID=... ESTABLISHMENT_ID=... scripts/vendedor-teste.py
"""
import json, os, re, sys, urllib.request

BASE = os.environ.get("API_URL", "http://127.0.0.1:8080")
KEY = os.environ["ADMIN_KEY"]
TENANT = os.environ.get("TENANT_ID", "11111111-1111-1111-1111-111111111111")
EST = os.environ["ESTABLISHMENT_ID"]
CEP = os.environ.get("CEP_ATENDIDO", "32310200")  # CEP de um bairro que a loja atende (padrão: Eldorado, Contagem)
VERBOSE = "-v" in sys.argv

state = None
transcript = []

def say(message):
    global state
    body = {"message": message, "customerName": "Cliente Robô"}
    if state:
        body["state"] = state
    req = urllib.request.Request(
        f"{BASE}/api/admin/establishments/{EST}/zest/simulate", json.dumps(body).encode(),
        {"Content-Type": "application/json", "X-Admin-Key": KEY, "X-Tenant-Id": TENANT})
    data = json.load(urllib.request.urlopen(req, timeout=30))
    state = data["state"]
    transcript.append((message, data["reply"]))
    if VERBOSE:
        print(f">> {message}\n{data['reply']}\n-----")
    return data

def option_number(reply, needle):
    for line in reply.splitlines():
        m = re.match(r"\*(\d+)\*\s+(.*)", line)
        if m and needle.lower() in m.group(2).lower():
            return m.group(1)
    return None

# Respostas do cliente conforme o que o vendedor pergunta (primeira regra que casa).
def answer(reply):
    low = reply.lower()
    if "ainda não entregamos" in low:
        print("FALHOU: o CEP de teste não é de um bairro atendido. Defina CEP_ATENDIDO com um CEP de bairro cadastrado.")
        sys.exit(1)
    if "confirmar pedido" in low:
        return option_number(reply, "confirmar") or "1"
    if "como vai pagar" in low:
        return option_number(reply, "pix") or "1"
    if "o que você vai querer" in low:
        return "1"
    if "finalizar pedido" in low and "adicionar mais" in low:
        return option_number(reply, "finalizar") or "2"
    if "quantas unidades" in low:
        return "1"
    if "adicionais" in low:
        return "0"
    if "responda o número do item" in low:
        return "1"
    if "responda o número" in low:
        return "1"
    if "entrega" in low and "retirada" in low:
        return option_number(reply, "entrega") or "1"
    if "cep" in low:
        return CEP
    if re.search(r"n[úu]mero", low) and "?" in reply:
        return "100"
    if "complemento" in low:
        return "0"
    if "referência" in low or "referencia" in low:
        return "perto da padaria"
    if "observa" in low:
        return "não"
    if "nome" in low and "?" in reply:
        return "Cliente Robô"
    if "confirm" in low or "*1* sim" in low or "fechar" in low:
        return "1"
    if "bairro" in low:
        return "Centro"
    return None

first = say("quero pedir")
reply = first["reply"]
saw_payment_menu = None
for _ in range(40):
    if "como vai pagar" in reply.lower():
        saw_payment_menu = reply
    if first.get("orderWouldBeCreated"):
        break
    nxt = answer(reply)
    if nxt is None:
        print("TRAVOU: o robô não sabe responder a isto:\n" + reply)
        sys.exit(2)
    first = say(nxt)
    reply = first["reply"]

fails = []
if not first.get("orderWouldBeCreated"):
    fails.append("o pedido não fechou")
if saw_payment_menu is None:
    fails.append("o vendedor nunca perguntou a forma de pagamento")
else:
    if option_number(saw_payment_menu, "pix") is None:
        fails.append("não ofereceu Pix")
    if option_number(saw_payment_menu, "pix aqui no whatsapp") is None:
        fails.append("Pix não é 'aqui no WhatsApp' (conta Mercado Pago não configurada na API?)")
    for needle in ("dinheiro", "cartão na entrega"):
        if option_number(saw_payment_menu, needle) is None:
            fails.append(f"faltou a opção '{needle}'")

print(f"{len(transcript)} mensagens trocadas")
if fails:
    print("FALHOU:\n- " + "\n- ".join(fails))
    sys.exit(1)
print("PASSOU: o vendedor levou o pedido do início ao fim e ofereceu Pix no WhatsApp.")
