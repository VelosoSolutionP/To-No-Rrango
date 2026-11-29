#!/usr/bin/env python3
"""Clientes aleatórios: cada um pede de um jeito (frase solta, erro de digitação, quantidade, pagamento)
e a IA do To-No-Rango precisa levar até o pedido confirmado. Mostra onde travou.
Uso: ADMIN_KEY=... ESTABLISHMENT_ID=... python3 scripts/cliente-aleatorio.py [quantidade] [-v]"""
import json, os, random, re, sys, urllib.request

BASE = os.environ.get("API_URL", "http://127.0.0.1:8080")
KEY, EST = os.environ["ADMIN_KEY"], os.environ["ESTABLISHMENT_ID"]
TENANT = os.environ.get("TENANT_ID", "11111111-1111-1111-1111-111111111111")
CEP = os.environ.get("CEP_ATENDIDO", "32310200")
N = int(next((a for a in sys.argv[1:] if a.isdigit()), 10))
VERBOSE = "-v" in sys.argv

PEDIDOS = ["quero pedir", "oi, quero um {p}", "me ve {q} {p}", "{p}", "queria {q} {p} por favor", "bora de {p}",
           "manda {q} {p} ai", "boa noite, tem {p}?", "fazer um pedido", "quero {p}"]
PRODUTOS = os.environ.get("PRODUTOS", "Açaí 500ml,Combo do Veloso,açai,combo").split(",")
ENTREGA = ["entrega", "pode entregar", "delivery", "entregar aqui", "é pra entrega"]
RETIRADA = ["retirada", "vou buscar", "retiro ai"]
FINALIZAR = ["finalizar", "só isso", "pode fechar", "fechar pedido", "pronto"]
CONFIRMAR = ["confirmar", "confirmo", "sim", "pode confirmar", "tá certo"]
PAGAMENTO = ["pix", "dinheiro", "cartão na entrega", "vou de pix", "pago no pix"]

def run(seed):
    r = random.Random(seed)
    state, log = None, []
    def say(m):
        nonlocal state
        body = {"message": m, "customerName": f"Cliente {seed}"}
        if state: body["state"] = state
        req = urllib.request.Request(f"{BASE}/api/admin/establishments/{EST}/zest/simulate", json.dumps(body).encode(),
            {"Content-Type": "application/json", "X-Admin-Key": KEY, "X-Tenant-Id": TENANT})
        d = json.load(urllib.request.urlopen(req, timeout=30)); state = d["state"]; log.append((m, d["reply"])); return d["reply"]
    entrega = r.random() < .8
    p = r.choice(PRODUTOS)
    reply = say(r.choice(PEDIDOS).format(p=p, q=r.choice(["1", "2", "um", "dois"])))
    for _ in range(40):
        low = reply.lower()
        if "pedido confirmado" in low or "nenhum pedido foi criado" in low: return True, log
        if "ainda não entregamos" in low: return False, log
        if "confirmar" in low and "alterar" in low: m = r.choice(CONFIRMAR)
        elif "como vai pagar" in low: m = r.choice(PAGAMENTO)
        elif "adicionar" in low and "finalizar" in low: m = r.choice(FINALIZAR)
        elif "entrega" in low and "retirada" in low: m = r.choice(ENTREGA if entrega else RETIRADA)
        elif "troco" in low: m = r.choice(["não", "pra 50", "100"])
        elif "cep" in low: m = CEP
        elif "referência" in low or "referencia" in low: m = r.choice(["perto da padaria", "não", "portão azul"])
        elif "complemento" in low or re.search(r"n[úu]mero", low) and "?" in reply: m = r.choice(["100", "100 apto 2", "s/n"])
        elif "nome" in low and "?" in reply and "item" not in low and "só o nome" not in low and "o que você vai querer" not in low: m = r.choice(["João", "Maria Silva", "Zé"])
        elif "quantas" in low: m = r.choice(["1", "2", "duas"])
        elif "observa" in low: m = "não"
        elif re.search(r"\*1\*", reply): m = "1"
        else: return False, log
        reply = say(m)
    return False, log

ok = 0
for i in range(N):
    done, log = run(i + int(os.environ.get("SEMENTE", "1")) * 1000)
    ok += done
    print(f"cliente {i+1}: {'OK' if done else 'TRAVOU'}")
    if not done or VERBOSE:
        for m, rep in log[-4:]: print(f"   cliente: {m}\n   ia: {rep[:140]!r}")
print(f"\n{ok}/{N} pedidos levados até o fim")
sys.exit(0 if ok == N else 1)
