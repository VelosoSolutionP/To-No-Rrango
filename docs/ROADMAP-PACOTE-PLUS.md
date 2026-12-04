# Roadmap: Pacote Plus (todos os nichos, moderno e didático)

Criado em 2026-12-02. Rascunho para o dono revisar. Itens marcados **[assumido]** são padrões que adotei para não travar e que podem ser trocados.

## 0. Princípios
1. **Um botão, a IA faz o trabalho.** Cada rotina (cotar, comprar, emitir nota, mandar guia ao contador) tem um botão e um resumo em português simples antes de confirmar.
2. **Moderno e didático, não futurista [assumido].** Mantém as cores ZEST, tira os efeitos de HUD/neon (`admin-hud.css`, `admin-neon.css`, `hud-public.css`), tema claro por padrão, botões grandes, textos curtos, um assistente de primeiros passos com checklist.
3. **Não depender de API que não existe.** Todo fornecedor entra por um canal universal (WhatsApp, e-mail, planilha, XML de NF-e). API própria do fornecedor é um bônus, só ligada depois de ler a documentação e testar.
4. **Tudo rastreado.** Todo pedido, compra e cotação tem linha do tempo.

## 1. Onde estamos (verificado no código)
| Área | Estado |
|---|---|
| Cardápio, pedido, PDV com caixa, combos, promoção, agendamento | Pronto |
| Pix/cartão Mercado Pago, comanda não fiscal | Pronto |
| WhatsApp com bot por regras, áudio, entregador com código | Pronto |
| Rastreio do entregador com mapa | Pronto |
| Estoque, fornecedores e compras (`/suppliers`, `/purchases`) | Existe, sem cotação |
| Fiscal: NFC-e, NF-e, SPED via ACBr; portal `/contador` com troca de mensagens e pacote | Codificado; **não validado na SEFAZ** (falta certificado A1 real) |
| Setor cozinha/bar por item | Existe; tela dedicada em tempo real **a conferir** |
| Cupom | Quase nada (1 arquivo) |
| Cotação, fidelidade/cashback, "pedir de novo", linha do tempo do cliente | Não existe |

## 2. Funcionalidades novas, por onda

### Onda 1: vender mais e recomprar (CONCLUÍDA em 2026-12-03)
- **Pedir de novo** em 1 toque (cardápio e WhatsApp "repetir"): **FEITO**.
- **Cupom** (percentual ou valor, pedido mínimo, validade, limite de uso): **FEITO e publicado em 2026-12-02** (painel Cadastros > Cupons e campo no carrinho). Frete grátis e primeira compra: **FEITO**.
- **Recuperação de venda perdida:** Pix/online não pago, carrinho abandonado, conversa parada no meio (junto com a resposta automática) e cliente sumido com cupom (desligado até a loja ligar). **FEITO em 2026-12-03.**
- **Fidelidade com cashback**: **FEITO**. Desligado até a loja ligar; 3% padrão; uso no cardápio exige código no WhatsApp.
- **Linha do tempo do pedido** para o cliente: recebido, pago, em preparo, pronto (com foto), saiu, entregue. Usa o `OrderStatusHistory` que já existe.
- ~~PWA~~ descartado pelo dono: o app será em Flutter, consumindo a mesma API.
  - **App Flutter** (pasta `mobile/`): cliente e, desde 2026-12-04, o sistema inteiro da loja em telas nativas. Falta testar em aparelho, notificação, cashback na sacola e publicação na Google Play.
- **Estimativa de tempo** pelo histórico real da loja: **FEITO**.

### Onda 2: cozinha em tempo real (CONCLUÍDA em 2026-12-03: atualiza em 3 s, tela cheia que não apaga, som, pedido novo pisca, atraso ajustável, tempo por etapa, filtro cozinha/chapa/bar, pedidos esquecidos fora da tela)
- **Tela de cozinha em tela cheia** (KDS): cartões por pedido, cor por atraso, som ao chegar, botão grande "pronto", tempo por etapa, filtro cozinha/bar/chapa.
- **Foto do pedido pronto** com 1 toque, que vai para a linha do tempo do cliente: **FEITO**.
- **Câmera da cozinha ao vivo** (opcional, para quem quiser): **FEITO em 2026-12-03**. Descrição para o cliente: *"O seu cliente acompanha a cozinha enquanto o pedido dele está em preparo. Só funciona se a loja tiver um aparelho de vídeo que dê para conectar: celular, tablet ou notebook com câmera, ou webcam USB num computador. Câmera de segurança (DVR/IP) não conecta direto."* Imagens a cada 3 s, sem som e sem gravação, desligada até a loja ativar e declarar que avisou a equipe.

### Onda 3: compras e cotação (CONCLUÍDA em 2026-12-03)
Definido pelo dono: **o fornecedor preenche e anexa um documento**; o sistema confere, responde e negocia para baixo (5% já é aceitável, quanto mais melhor), usando o que os outros ofereceram **quando a loja permitir**.
- Painel > Cotação: puxa o que está no estoque mínimo ou aceita itens digitados; manda o link por WhatsApp.
- Fornecedor: preço por item, frete, prazos, pedido mínimo e **documento obrigatório** (PDF com texto, XLSX, CSV, XML, foto).
- Conferência automática do documento (foto ou PDF digitalizado fica marcado para o dono conferir).
- Negociação em até 3 rodadas (10%, 6%, 3% abaixo da referência). Preço nunca sobe. Só cita concorrência quando é verdade.
- Melhor compra considerando frete e pedido mínimo; botão de comprar envia o pedido a cada fornecedor.
- Economia do mês na Visão geral e na Cotação (só compra fechada, sem frete).
- O negociador é por regras. **Pendente:** leitura de foto/áudio por IA, que pela regra "IA só dentro do ZEST" entra depois, pela interface de leitura de documento.
- Entrada de estoque pela NF-e continua na tela Estoque.
- **Fornecedores de BH e Grande BH:** cadastro curado ainda não feito.

### Onda 4: contador e fiscal prontos na assinatura (parte sem dependência externa CONCLUÍDA em 2026-12-04)
- **FEITO:** Gestão > Contabilidade (nome, e-mail, WhatsApp, sistema usado), lembrete na Visão geral, convite automático ao portal quando a loja tem o módulo fiscal.
- **FEITO:** fechamento mensal em planilha (vendas, por dia, formas de pagamento, compras e XML de compras) por link próprio, para qualquer regime; envio sozinho no dia escolhido (desligado até a loja marcar).
- **FEITO:** demonstrativo das guias para conferência dentro do pacote fiscal (Lucro Presumido/Real).
- **FEITO em 2026-12-04:** fiscal aberto para **Simples Nacional e MEI** (CSOSN na NFC-e e NF-e, validado no esquema oficial; NFS-e com as opções de ME/EPP e MEI). SINTEGRA e SPED seguem só para Presumido e Real.
- **FEITO em 2026-12-04:** **IBS e CBS de 2026** (0,9% e 0,1%, CST 000, cClassTrib 000001) na NFC-e e NF-e de Presumido e Real pelo certificado A1.
- **Falta no IBS/CBS (antes de janeiro de 2027):** alíquotas de 2027; Simples/MEI em 2027; classificação por produto (cesta básica, bares e restaurantes, a confirmar com a contadora); caminho ACBr.
- **Falta:** configurar o envio de e-mail no servidor; homologar NFC-e, NF-e e NFS-e com certificado A1 (a NFS-e não tem esquema no projeto: só a homologação confirma); exportação no layout do sistema da contadora.
- **No cadastro da loja**, perguntar: nome da contadora, e-mail, WhatsApp e **qual sistema ela usa**. Gera convite automático para o portal `/contador`.
- **Entrega mensal automática** ao contador: pacote de XMLs, relatório de vendas, SPED quando o regime exigir. Já existe `accountant-package`; falta agendar e mandar sozinho.
- **Guias:** o sistema calcula e gera o demonstrativo para o contador conferir (Presumido e Real; o DAS do Simples é da contadora). A emissão oficial da guia (DAS, DARF) continua com a contadora ou com o sistema dela. Não prometo gerar guia paga sem ela.
- **Conectores por sistema contábil:** exportação nos layouts que cada sistema importa, feita um por vez conforme descobrirmos qual a contadora usa.
- **Fiscal continua módulo à parte**, como o dono definiu. Pré-requisito para vender: validar NFC-e na homologação com certificado A1.

### Onda 5: nichos
Cada nicho vira um **modelo de loja** (cardápio, campos, fluxos prontos), escolhido no cadastro:
| Nicho | Extras plausíveis |
|---|---|
| Restaurante/marmitaria | cardápio do dia, marmita por dia da semana, assinatura semanal |
| Lanchonete/hamburgueria | montagem de lanche, adicionais, ponto da carne |
| Pizzaria | meio a meio, borda, tamanho |
| Açaí/sorveteria | monte o seu, balança por peso |
| Padaria/confeitaria | encomenda com data, sinal de reserva, foto de referência |
| Adega/distribuidora | atacado por caixa/fardo, tabela por faixa, recompra, controle de idade |
| Bar | comanda aberta, divisão de conta, gorjeta |
| Café | fidelidade por selo, retirada rápida |

## 3. Balanço: onde estamos atrás e à frente
Sem copiar nada: as ideias abaixo saem do que o consumidor espera de qualquer app de pedido hoje.
- **Atrás:** (1) descoberta e audiência, porque o grande apelo dos apps de marketplace é ter milhões de clientes já dentro; (2) recompra e retenção (pedir de novo, cupom, cashback); (3) app instalável e notificação; (4) previsão de tempo; (5) confiança social (avaliações visíveis, selo).
- **À frente:** zero comissão por pedido, cliente é da loja e não do app, venda por conversa no WhatsApp, rastreio próprio, fiscal e contador, PDV, estoque e compras, cotação por IA.
- **Leitura honesta:** a diferença que o dono sente é, em boa parte, **audiência**, e funcionalidade não resolve isso sozinha. O que equilibra é fazer **cada loja trazer e reter a sua própria base** (Onda 1) e entregar o que o marketplace não entrega (Ondas 3 e 4).

## 4. Ordem recomendada
1. Onda 1 (rápida, visível ao cliente final).
2. Onda 2 (cozinha), em paralelo com a revisão visual moderna.
3. Onda 4, validação fiscal em homologação (depende do certificado A1).
4. Onda 3 (cotação), a maior e a mais diferenciada.
5. Onda 5 conforme os primeiros clientes de cada nicho.

## 5. Pontos que dependem de fora (não consigo resolver sozinho)
- Certificado A1 de um CNPJ para homologar NFC-e/NF-e.
- Lista de fornecedores reais e quais têm API. Só confirmo API lendo a documentação do fornecedor.
- Qual sistema contábil a primeira contadora usa.
- Preço do pacote Plus (nada definido; qualquer número seria chute).
