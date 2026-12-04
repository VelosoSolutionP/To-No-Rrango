# To-No-Rango (app Flutter)

Um app só, duas entradas, usando a mesma API do site.

- **Cliente:** abre a loja pelo link, monta a sacola, paga (Pix, dinheiro, cartão), acompanha o pedido, pede de novo e avalia.
- **Loja:** entra com o e-mail e a senha do painel e tem o sistema inteiro em telas nativas:
  - Operação: visão geral e relatórios, checkout e caixa, mesas, pedidos (comanda em PDF, entregador, estorno, linha do tempo), cozinha, distribuição e câmera da cozinha.
  - Cadastros: produtos (fotos, importação por código de barras), cardápio, clientes, cupons e fidelidade, fornecedores.
  - Gestão: cotação, estoque, financeiro, fiscal (NFC-e, NF-e, NFS-e, notas recebidas, DANFE em PDF, apuração, SINTEGRA/SPED, contador, API), contabilidade, avaliações.
  - WhatsApp, ZEST IA, radar de ofertas (só plataforma), compras, integrações e configurações.

## Rodar

```bash
flutter pub get
flutter test
flutter run                                   # usa o servidor de produção
flutter run --dart-define=API_URL=http://IP:8080
flutter build apk --release                   # para instalar e testar
flutter build appbundle --release             # para a Google Play
```

## Antes de publicar na Google Play

1. Criar a chave de envio (guarde o arquivo e a senha fora do repositório; perder a chave atrasa atualizações):
   ```bash
   keytool -genkey -v -keystore ~/chaves/tonorango-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```
2. Criar `android/key.properties` (já ignorado pelo git):
   ```
   storeFile=/home/SEU_USUARIO/chaves/tonorango-upload.jks
   storePassword=...
   keyAlias=upload
   keyPassword=...
   ```
3. Conta no Google Play Console, política de privacidade publicada, capturas de tela e descrição.

## Ainda não tem

- Teste num aparelho Android de verdade (as telas foram testadas na versão web do app).
- Notificação no celular com o app fechado (precisa de projeto no Firebase).
- Uso do saldo de cashback na sacola.
- Mapa do entregador dentro do app (abre a página do pedido).
- iOS: o projeto existe, mas compilar exige um Mac.
