# House LiDAR 3D (App iOS + Servidor 3D Local — Custo Zero no Windows)

Projeto completo para escanear sua casa usando o **sensor LiDAR do iPhone** (iPhone 12 Pro ou superior com iOS 16+) e montar o modelo 3D interativo no seu PC Windows — **sem Mac, sem App Store e 100% gratuito**.

---

## Estrutura do Projeto

- `ios-app/` — Aplicativo iOS nativo em **SwiftUI + RoomPlan (LiDAR)** que escaneia cômodos, exporta `.usdz` e envia a geometria 3D pelo Wi-Fi para o seu PC.
- `.github/workflows/build-ios.yml` — Workflow do **GitHub Actions** que compila o app em um Mac virtual gratuito na nuvem e gera o arquivo `HouseLidar3D.ipa`.
- `server/` — Servidor local Node.js (zero dependências) + **Visualizador 3D interativo em Three.js** para juntar os cômodos da casa, ver planta baixa e exportar `.glb` / `.usdz`.

---

## Passo 1 — Compilar o App iOS na Nuvem (Grátis, sem Mac)

1. Crie uma conta gratuita no [GitHub](https://github.com) (se ainda não tiver) e crie um repositório novo (ex: `house-lidar-3d`).
2. Abra o PowerShell nesta pasta e envie o projeto para o seu repositório:
   ```powershell
   git init
   git add .
   git commit -m "Initial House LiDAR 3D app and server"
   git branch -M main
   git remote add origin https://github.com/SEU_USUARIO/house-lidar-3d.git
   git push -u origin main
   ```
3. No GitHub, abra a aba **Actions** do repositório.
4. Aguarde o workflow **Build iOS IPA (Unsigned)** finalizar (~3 a 5 minutos).
5. Role até a seção **Artifacts** no final da página do workflow e baixe **`HouseLidar3D-ipa`**. Descompacte o `.zip` para obter o **`HouseLidar3D.ipa`**.

---

## Passo 2 — Instalar no seu iPhone pelo Windows (Sem App Store)

1. Instale no Windows (tudo gratuito):
   - **iTunes** (versão instalador direto do site da Apple, não da Microsoft Store)
   - **[Sideloadly](https://sideloadly.io/)** (ou **[AltStore](https://altstore.io/)** se quiser renovação automática pelo Wi-Fi)
2. Conecte o iPhone ao PC pelo cabo USB e toque em **Confiar neste computador** no iPhone.
3. Abra o **Sideloadly**:
   - Arraste o arquivo **`HouseLidar3D.ipa`** para o campo de IPA.
   - Digite seu **Apple ID** normal (gratuito).
   - Clique em **Start** e confirme o código de 2 fatores da Apple.
4. No iPhone:
   - Vá em **Ajustes → Geral → Gestão de VPN e Dispositivo**, toque no seu Apple ID e clique em **Confiar**.
   - Se o iOS pedir, ative o **Modo de Desenvolvedor** em **Ajustes → Privacidade e Segurança → Modo de Desenvolvedor** e reinicie o iPhone.

> **Nota sobre conta Apple gratuita:** O certificado vale por **7 dias**. Depois desse prazo, basta conectar o iPhone e clicar em **Start** no Sideloadly novamente (ou usar o AltStore, que renova sozinho pelo Wi-Fi).

---

## Passo 3 — Rodar o Servidor 3D Local no Windows

1. Dê um duplo clique em **`server/start.bat`** (ou execute `node server/server.js` no PowerShell).
2. O terminal vai mostrar dois endereços:
   - **No PC:** `http://localhost:3000` (abra no navegador para ver o visualizador 3D — você já pode clicar em **Carregar Demo** para testar!).
   - **No iPhone:** algo como `http://192.168.1.15:3000` (o IP da sua rede Wi-Fi local).
3. Se o Firewall do Windows perguntar, clique em **Permitir acesso em redes privadas**.

---

## Passo 4 — Escanear sua Casa em 3D

1. Abra o app **House LiDAR 3D** no iPhone (conectado no mesmo Wi-Fi do PC).
2. Digite o endereço `http://192.168.x.x:3000` exibido no terminal do PC e toque em **Testar conexão com o PC**.
3. Toque em **Novo Scan LiDAR**, aponte o iPhone devagar para as paredes, cantos, portas e móveis do cômodo e toque em **Finalizar Scan**.
4. Dê um nome ao cômodo (ex: *Sala*, *Cozinha*, *Quarto*) e salve.
5. Toque em **Enviar pro PC** — o cômodo aparece automaticamente em 3D no navegador do seu PC!
6. Use os controles deslizantes (**X, Z, Girar**) no painel lateral do navegador para encaixar vários cômodos lado a lado e clique em **Exportar .GLB** quando quiser salvar a casa inteira em 3D.
