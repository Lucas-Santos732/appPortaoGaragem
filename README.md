# 🚗 Garagem Inteligente (Smart Garage Gate Controller)

Aplicativo Flutter de alta performance e segurança para controle e automação de portões de garagem utilizando comunicação **Bluetooth Low Energy (BLE)** com microcontroladores **ESP32**.

Desenvolvido com foco em **segurança criptográfica**, **ergonomia veicular** (smartphones e centrais multimídia/tablets) e **automação por proximidade**.

---

## 🎯 Objetivo do Projeto

Eliminar a necessidade de controles remotos RF convencionais (que sofrem com clonagem e alcance limitado), substituindo-os por um sistema inteligente, seguro e integrado ao veículo ou smartphone do usuário.

### Principais Diferenciais
- 🔐 **Autenticação Criptográfica Segura**: Proteção contra ataques de repetição (*replay attacks*) através de desafios *nonce* temporários.
- 📡 **Abertura Inteligente por Proximidade (RSSI)**: O portão só aciona automaticamente se o sinal estiver forte o suficiente (ex: veículo próximo da garagem).
- 📲 **Integração Veicular e Background (Android)**: Abertura automática ou notificação em alta prioridade quando o smartphone conecta ao Bluetooth do carro ou detecta a aproximação.
- 🖥️ **Interface Adaptativa (Mobile & Central Multimídia/Tablet)**: Layout com botões grandes de acionamento e modo escuro otimizado para segurança ao volante.
- ⚙️ **Configurações Centralizadas via `.env`**: Parâmetros de rede, UUIDs, PINs e timeouts desacoplados do código-fonte.

---

## 🏗️ Arquitetura e Fluxo de Funcionamento

```
+-------------------------------------------------------------+
|                      FLUTTER APP / TABLET                   |
|  - UI Adaptativa (Mobile / Tablet Landscape)                |
|  - Gerenciamento de Estado (BluetoothService ChangeNotifier)|
|  - Configuração via .env & SharedPreferences                |
+-------------------------------------------------------------+
                               |
                   [BLE - Bluetooth Low Energy]
                               |
+-------------------------------------------------------------+
|                      MICROCONTROLADOR ESP32                 |
|  - Serviço GATT Customizado                                 |
|  - Validação de Handshake & Token de Transação              |
|  - Relé / Pulso para Placa do Portão                        |
+-------------------------------------------------------------+
```

### 🔒 Fluxo de Segurança (Handshake & Acionamento)

1. **Descoberta e Conexão**: O app escaneia anúncios BLE buscando o `ESP32_DEVICE_NAME` configurado.
2. **Desafio de Autenticação**:
   - App envia `CONNECT`
   - ESP32 responde com `CHALLENGE:<nonce_aleatorio>`
   - App calcula o hash HMAC do nonce com o `ESP32_SECURITY_PIN` e envia `AUTH:<hash>`
   - ESP32 valida e responde `AUTH_OK`
3. **Acionamento Seguro do Portão**:
   - App solicita token de transação único (`GET_TX_TOKEN`)
   - ESP32 responde com `TX_TOKEN:<tx_nonce>`
   - App assina a transação e envia `TRIGGER:<hash>`
   - Se o RSSI estiver dentro do limite seguro (`BLE_RSSI_THRESHOLD`), o ESP32 aciona o relé do portão e responde `TRIGGER_OK`.

---

## 📂 Estrutura do Projeto

```
appPortaoGaragem/
├── .env                       # Variáveis de ambiente locais (PINs, UUIDs, Timeouts)
├── .env.example               # Modelo de configuração para o repositório
├── run_debug.sh               # Script interativo de execução rápida em dispositivos
├── android/                   # Configurações nativas Android
│   └── app/src/main/kotlin/.../BluetoothConnectionReceiver.kt # BroadcastReceiver p/ detecção automática
├── lib/
│   ├── main.dart              # Inicialização do Flutter e carregamento do .env
│   ├── pages/
│   │   └── home_page.dart     # Interface do painel de controle e configurações
│   ├── services/
│   │   └── bluetooth_service.dart # Lógica BLE, criptografia e conexão com ESP32
│   ├── theme/
│   │   └── app_theme.dart     # Paleta de cores Obsidian, tipografia e tema escuro
│   └── widgets/
│       ├── garage_logo.dart   # Logo vetorizado customizado
│       └── responsive_layout.dart # Gerenciador de responsividade celular/tablet
└── test/
    └── widget_test.dart       # Testes automatizados de interface e inicialização
```

---

## ⚙️ Variáveis de Ambiente (`.env`)

As configurações sensíveis e parâmetros de conexão ficam no arquivo `.env`. Para iniciar:

1. Copie o arquivo de exemplo:
   ```bash
   cp .env.example .env
   ```

2. Ajuste os valores conforme sua instalação:

| Variável | Descrição | Exemplo Padrão |
| :--- | :--- | :--- |
| `ESP32_DEVICE_NAME` | Nome do Bluetooth emitido pelo ESP32 | `ESP32-Portao` |
| `ESP32_SECURITY_PIN` | PIN/Chave secreta compartilhada para autenticação | `123456` |
| `ESP32_SERVICE_UUID` | UUID do serviço GATT BLE do ESP32 | `4fafc201-1fb5-459e-8fcc-c5c9c331914b` |
| `ESP32_CHARACTERISTIC_UUID` | UUID da característica GATT de leitura/escrita | `beb5483e-36e1-4688-b7f5-ea07361b26a8` |
| `BLE_RSSI_THRESHOLD` | Limite de sinal mínimo (dBm) para acionamento automático | `-65` |
| `BLE_SCAN_TIMEOUT` | Tempo limite (em segundos) para busca do dispositivo | `10` |
| `BLE_AUTH_TIMEOUT` | Tempo limite (em segundos) de resposta para autenticação | `5` |
| `DEFAULT_AUTO_OPEN` | Ativação padrão da abertura automática por aproximação | `true` |
| `DEFAULT_AUTO_CONNECT` | Ativação padrão da conexão ao iniciar o app | `true` |
| `DEVICE_LABEL_MOBILE` | Nome do dispositivo smartphone nos logs de depuração | `Celular` |
| `DEVICE_LABEL_TABLET` | Nome do dispositivo tablet/painel nos logs de depuração | `Tablet Central` |


---

## 🚀 Como Executar o Projeto

### Pré-requisitos
- [Flutter SDK](https://docs.flutter.dev/get-started/install) (versão `>= 3.10.8`)
- Dispositivo Android (ou emulador compatível com BLE) com Depuração USB ativada

### Instalação e Execução

1. Instale as dependências:
   ```bash
   flutter pub get
   ```

2. Execute através do script interativo (detecta automaticamente celular e tablet):
   ```bash
   ./run_debug.sh
   ```

   *Ou via comando padrão do Flutter:*
   ```bash
   flutter run
   ```

3. Para executar os testes de validação:
   ```bash
   flutter test
   ```

---

## 📱 Funcionalidades no Aplicativo

- **Botão Central de Acionamento**: Indicador circular com animação de pulso e feedback visual de status (Conectado, Desconectado, Enviando Sinal, Sucesso).
- **Ajuste Dinâmico de PIN**: Permite alterar o PIN em tempo real pelo menu de configurações sem recompilar o app.
- **Detecção de Tablet / Central Multimídia**: Se executado em telas maiores na horizontal (como centrais Android de carro), o layout se divide em área do motorista e painel de ajustes.
- **Log e Diagnóstico**: Exibição da intensidade do sinal em tempo real (RSSI dBm) e status do handshake de segurança.
