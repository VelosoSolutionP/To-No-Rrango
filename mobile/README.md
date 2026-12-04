# To-No-Rango (app Flutter)

Um app só, duas entradas, usando a mesma API do site.

- **Cliente:** abre a loja pelo link, monta a sacola, paga (Pix, dinheiro, cartão), acompanha o pedido, pede de novo e avalia.
- **Loja:** entra com o e-mail e a senha do painel, aceita e avança pedidos, manda foto do pedido pronto e usa a tela de cozinha.

O restante do painel abre no navegador.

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

- Notificação no celular com o app fechado (precisa de projeto no Firebase).
- Uso do saldo de cashback na sacola.
- Mapa do entregador dentro do app (abre a página do pedido).
- iOS: o projeto existe, mas compilar exige um Mac.
