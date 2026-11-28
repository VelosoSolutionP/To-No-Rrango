#!/usr/bin/env node
/**
 * Cria no Hotel do ZEST (VS-IA) o agente de ACOMPANHAMENTO de pedidos do To-No-Rango, pela criação
 * automática do 0007 (pesquisa, cria, testa e homologa quando o risco é baixo).
 * Proposta aprovada pelo dono em 2026-11-28. O agente não vende: só acompanha (a regra vai ao ZEST
 * em AgentRules, pela config do conector).
 *
 * Uso (a sessão é a do criador no console do Hotel; sem ela o Hotel recusa):
 *   HOTEL_TOKEN=<x-crm-token da sessão> node scripts/criar-agente-hotel.mjs            # mostra o que enviaria
 *   HOTEL_TOKEN=<x-crm-token da sessão> node scripts/criar-agente-hotel.mjs --criar    # cria de verdade
 * HOTEL_URL muda o endereço (padrão https://zest.velososolution.com.br).
 */
const url = (process.env.HOTEL_URL || 'https://zest.velososolution.com.br').replace(/\/$/, '');
const token = process.env.HOTEL_TOKEN || '';
const criar = process.argv.includes('--criar');

const pedido = {
  nome: 'Atendente de pedidos To-No-Rango',
  nicho: 'delivery',
  empresaTipo: 'nome',
  empresaIdentificador: 'Veloso Solution',
  aceite: true,
  autorizado: true,
};

console.log(`${url}/crm/api/hotel/criar-automatico`);
console.log(JSON.stringify(pedido, null, 2));

if (!criar) {
  console.log('\n(simulação: nada foi enviado; use --criar)');
  process.exit(0);
}
if (!token) {
  console.error('Falta HOTEL_TOKEN (x-crm-token da sessão do criador).');
  process.exit(2);
}

const resposta = await fetch(`${url}/crm/api/hotel/criar-automatico`, {
  method: 'POST',
  headers: { 'Content-Type': 'application/json', 'x-crm-token': token },
  body: JSON.stringify(pedido),
});
const corpo = await resposta.json().catch(() => ({}));
console.log(resposta.status, JSON.stringify(corpo, null, 2).slice(0, 3000));
process.exit(resposta.ok && !corpo.erro ? 0 : 1);
