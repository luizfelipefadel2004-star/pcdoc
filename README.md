# 🩺 PCdoc: o check-up que avisa antes do seu PC quebrar

> Seu notebook não morre do nada. Antes de a bateria estufar, de um capacitor queimar ou de o SSD sumir, o Windows já registrou os sinais. O PCdoc lê esses sinais em 3 minutos e entrega um painel com **nota de 0 a 100**, **o que está ruim**, **o risco de deixar como está** e **como resolver**.

![Painel do PCdoc](docs/painel.png)

Funciona como skill do Claude ou como script solto. É **só leitura**: não altera, não apaga e não instala nada. Não precisa baixar nenhum programa. Foi pensado para Dell, mas roda em qualquer PC com Windows 10 ou 11.

---

## ⚠️ Antes de rodar: vai abrir um terminal, e isso é normal

Quando o PCdoc roda, acontece o seguinte:

1. O Windows pergunta **"Deseja permitir que este app faça alterações?"**. É o pedido de administrador, necessário para ler os logs de hardware e o SMART do disco. O script não altera nada.
2. Abre uma **janela preta ou azul do PowerShell** que fica uns 2–3 minutos passando texto. Ele está lendo bateria, disco, sensores e logs.
3. Podem aparecer janelas rápidas de `powercfg` ou `netsh`. São ferramentas do próprio Windows.
4. No fim, o **navegador abre sozinho** com o painel (`pcdoc_<data>.html`).

Nada é enviado para a internet. Tudo fica em `Documentos\PCdoc`. A única conexão é o teste de Wi-Fi: um ping no roteador e em `1.1.1.1`, mais uma consulta de DNS. O download do LibreHardwareMonitor só acontece se você pedir com `-BaixarLhm`.

> 🔒 **Privacidade:** os relatórios gerados (`.json`/`.html`) contêm Service Tag, nome do Wi-Fi e IP do roteador. Não poste esses arquivos publicamente.

> Não quer o pedido de admin? Rode sem admin. Funciona, mas sem SMART do disco, sem a temperatura exata da CPU e sem parte dos logs.

---

## 🌡️ Quer a temperatura exata da CPU? Instale o LibreHardwareMonitor (opcional)

**Não é obrigatório.** O PCdoc funciona sem ele e lê a GPU pelo driver da NVIDIA. Mas o Windows não informa a temperatura real da CPU, e em vários notebooks (ex.: Dell G15) ela simplesmente não aparece sem um leitor de sensores.

Para uma análise térmica mais precisa (CPU, pico, RAM, SSD):
- **Instalar:** `winget install LibreHardwareMonitor.LibreHardwareMonitor` (ou baixe em [github.com/LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases)), abra como Administrador e ative *Options → Remote Web Server*. O PCdoc lê automaticamente.
- **Ou sem instalar:** rode `.\pcdoc.ps1 -BaixarLhm`. O script baixa a versão portátil oficial só para a leitura.

> Versões recentes do LHM pedem o driver **PawnIO** para ler a CPU. Se a CPU continuar vazia, instale o LHM completo (ele oferece o PawnIO).

---

## 🚀 Como usar

**Com o Claude Code (plugin, 1 comando):**
```
/plugin marketplace add luizfelipefadel2004-star/pcdoc
/plugin install pcdoc@pcdoc
```
No Claude Code 2.1.275 ou mais novo, dá em um passo só: `/plugin install pcdoc --marketplace luizfelipefadel2004-star/pcdoc`. Depois é só pedir *"roda o PCdoc"* ou *"faz uma anamnese do meu PC"*.

**Com o Claude (app/claude.ai):** baixe o repo como .zip e envie a pasta como skill (`SKILL.md` + `scripts/pcdoc.ps1`).

**Sozinho:**
```powershell
# PowerShell como Administrador, na pasta do script
Set-ExecutionPolicy -Scope Process Bypass -Force
.\pcdoc.ps1             # completo (~2–3 min)
.\pcdoc.ps1 -Rapido     # sem busca no Windows Update e com pings curtos
```

| Parâmetro | Faz |
|---|---|
| `-Rapido` | pula a busca no Windows Update e encurta os testes de rede |
| `-NaoAbrir` | não abre o navegador no final |
| `-Saida <pasta>` | muda a pasta dos relatórios (padrão: `Documentos\PCdoc`) |
| `-Dias 30` | janela de dias olhada nos logs de eventos |
| `-Idioma en-US` | força a língua do painel (pt, en ou es; o padrão é a do Windows) |
| `-BaixarLhm` | baixa o LibreHardwareMonitor portátil (GitHub oficial) para ler a temperatura exata da CPU |
| `-LhmPath <pasta>` | usa um LibreHardwareMonitor que você já tem |
| `-RenderJson <arq>` | só regera o painel a partir de um `.json`, por exemplo um traduzido |

**Saída:** `pcdoc_<data>.html` (o painel), `.json` (os dados brutos), `.md` (o resumo) e `historico.csv` (a tendência entre execuções).

---

## 📊 O painel

- **Score 0–100.** A nota começa em 100, perde 20 pontos por item crítico e 7 por item de atenção. A partir de 85 é 🟢 Saudável, de 60 a 84 é 🟡 Atenção e abaixo de 60 é 🔴 Risco.
- **Prioridades.** Cada achado vem com o que é, ⏳ o risco se não resolver e 🛠 como resolver.
- **Abas:** Hardware, Programas (o que está rodando e talvez seja inútil, com a RAM recuperável), Segurança, Wi-Fi e Tendência (gráficos do histórico).

---

![Prioridades, riscos e soluções](docs/prioridades.png)

---

## 🔬 Cada dado coletado e por quê

### 1. Sistema
| Dado | De onde | Por quê |
|---|---|---|
| Fabricante, modelo, **Service Tag**, BIOS e data da BIOS | `Win32_ComputerSystem`, `Win32_BIOS` | A Service Tag consulta a garantia Dell. Uma BIOS velha é causa comum de bugs de bateria, térmica e sono. |
| CPU, GPU, RAM total, versão do Windows | CIM | Contexto, para saber se os limites fazem sentido para esse hardware. |
| Tempo ligado (uptime) | `Win32_OperatingSystem` | Muitos dias sem reiniciar acumulam vazamento de memória e updates pendentes. |

### 2. Bateria
| Dado | De onde | Por quê |
|---|---|---|
| Capacidade de fábrica vs. capacidade atual (Wh) → **saúde %** | `powercfg /batteryreport` | A Dell considera desgastada abaixo de 80%. Abaixo de 60% o risco de desligar do nada sobe, e a bateria pode estufar. |
| Histórico de capacidade → **perda %/mês** | batteryreport (histórico) | A velocidade da perda prevê quando ela chega a 60%. Perda acima de 2%/mês é anormal. |
| Autonomia atual vs. nova | batteryreport (estimativas) | Traduz o desgaste em horas reais de uso. |
| Ciclos de carga | batteryreport | Desgaste por uso. Algumas Dell informam 0 ciclos. |

### 3. Energia e placa-mãe (o "capacitor queimado")
| Dado | De onde | Por quê |
|---|---|---|
| **Kernel-Power 41**: desligamentos súbitos | Log de Sistema | É o sintoma número um de falha de fonte, VRM, capacitor ou bateria. Três ou mais em 30 dias é crítico. |
| **Kernel-Power 105**: trocas entre tomada e bateria | Log de Sistema | Muitas trocas por dia indicam conector de carga, cabo ou fonte com mau contato. |
| **Kernel-Processor-Power 37**: CPU limitada pelo firmware | Log de Sistema | A BIOS está segurando a CPU, geralmente por fonte não reconhecida (Dell) ou superaquecimento. |

### 4. Temperatura
| Dado | De onde | Por quê |
|---|---|---|
| Temperatura da CPU e pico | LibreHardwareMonitor (se houver), sensor ACPI da placa ou Dell Command Monitor | Acima de 95 °C há throttling e desgaste da solda e da pasta. |
| Temperatura da GPU | `nvidia-smi` (vem no driver NVIDIA) | Sensor confiável sem instalar nada. |
| **Calor em repouso** | Temperatura medida com a CPU abaixo de 35% e a GPU abaixo de 15% de uso | Como CPU e GPU dividem o mesmo dissipador, se a GPU passa de 60 °C ou a placa de 65 °C sem jogo aberto, é **poeira, pasta seca ou ventoinha**, e o alerta dispara cedo. |
| Velocidade da ventoinha | Dell Command Monitor (se houver) | Ventoinha a 0 RPM sob carga é falha iminente. |
| Fonte e confiabilidade de cada leitura | — | O painel mostra de onde veio cada número (alta ou média confiabilidade). |

### 5. RAM e processos
| Dado | De onde | Por quê |
|---|---|---|
| Uso de RAM %, **memória comprometida** (RAM + pagefile) | `Win32_OperatingSystem`, `Win32_PageFileUsage` | Comprometida acima de 85% causa travadas e apps fechando sozinhos. |
| Top processos por RAM e CPU | `Get-Process` + contadores | Mostra quem está pesando agora. |
| Itens que abrem com o Windows | Registro (Run), pasta Inicializar | Mais de 15 itens deixa o boot lento e consome RAM à toa. |

### 6. Programas possivelmente inúteis
| Dado | De onde | Por quê |
|---|---|---|
| Processos rodando que batem no catálogo: launchers de jogos, chat e música em segundo plano, atualizadores, assistentes, bloatware | Lista de processos + catálogo interno | Cada um é RAM e CPU gastos sem você usar. O painel soma a RAM recuperável. |
| Processos pesados sem janela | `Get-Process` (sem MainWindow) | Coisas rodando escondidas. |
| Programas instalados conhecidos como bloatware (antivírus trial, WebAdvisor, apps pré-instalados) | Registro (Uninstall) | Pesam e às vezes conflitam com o Defender. |

### 7. Segurança, atualizações e drivers
| Dado | De onde | Por quê |
|---|---|---|
| Antivírus ativos e estado do Defender | `SecurityCenter2`, `Get-MpComputerStatus` | Nenhum antivírus é crítico. Dois ao mesmo tempo deixa o PC lento e com conflitos. |
| Firewall por perfil | `Get-NetFirewallProfile` | Firewall desligado expõe o PC na rede. |
| Último update e updates pendentes | `Get-HotFix`, Windows Update (COM) | Mais de 45 dias sem update é risco de segurança e de bugs. |
| Reinício pendente | Registro | Updates que não terminaram de instalar. |
| Dispositivos com erro de driver | `Win32_PnPEntity` (ConfigManagerErrorCode) | Driver quebrado causa tela azul, Wi-Fi caindo ou som sumindo. |

### 8. Disco (SSD/HD)
| Dado | De onde | Por quê |
|---|---|---|
| Estado de saúde e desgaste % | `Get-PhysicalDisk`, `Get-StorageReliabilityCounter` | Um SSD com desgaste acima de 70% está no fim da vida útil. |
| Erros de leitura e escrita, temperatura e horas ligadas | Storage reliability counters | Erros crescentes antecedem a perda de dados. |
| SMART 5, 187, 188, 197 e 198 + log NVMe | `smartctl` (se instalado) | Pelos dados da Backblaze, qualquer valor acima de 0 nesses atributos prevê falha do disco. |
| Espaço livre no C: | `Get-Volume` | Abaixo de 10% o Windows fica lento; abaixo de 5% os updates falham e o sistema pode corromper. |
| Eventos de disco 7, 11, 51, 129, 153, 157 e NTFS 55, 98 | Log de Sistema | Blocos ruins, timeouts e corrupção do sistema de arquivos. |

### 9. Hardware e estabilidade
| Dado | De onde | Por quê |
|---|---|---|
| **WHEA-Logger** (erros de hardware corrigidos e fatais) | Log de Sistema | É o próprio processador ou a placa reportando erro. Fatal é crítico; muitos corrigidos são alerta de placa ou RAM. |
| Telas azuis (BSOD) | Log de Aplicativo (WER 1001) | Frequência e códigos indicam driver, RAM ou disco. |
| Resets do driver de vídeo (4101) | Log de Sistema | GPU instável, superaquecida ou com driver ruim. |
| Resultado do teste de memória (1202) | Log MemoryDiagnostics | Confirma se a RAM está com defeito. |
| Índice de confiabilidade (1–10) | `Win32_ReliabilityStabilityMetrics` | A nota de estabilidade do próprio Windows. |
| Tempo de boot | Diagnostics-Performance 100 | Boot lento indica muitos itens na inicialização ou disco ruim. |

### 10. Wi-Fi e rede
| Dado | De onde | Por quê |
|---|---|---|
| Sinal %, banda (2,4 ou 5 GHz), canal, padrão (Wi-Fi 4/5/6), velocidade do link | `netsh wlan show interfaces` | Sinal abaixo de 65% ou rede em 2,4 GHz tendo 5 GHz disponível é a causa clássica de lentidão. |
| Suporte a 5 GHz e driver do adaptador | `netsh wlan show drivers`, `Get-NetAdapter` | Mostra se dá para usar uma banda melhor. |
| Economia de energia do adaptador | Configuração do adaptador | Pode derrubar o Wi-Fi quando ele fica ocioso. |
| Ping e perda até o roteador e até a internet (`1.1.1.1`) | Ping ICMP | Separa problema do Wi-Fi da casa (roteador) de problema da operadora. |
| Tempo de DNS | `Resolve-DnsName` | Acima de 150 ms deixa toda página lenta para abrir. Dá para resolver trocando o DNS. |
| Tráfego em segundo plano e programas com mais conexões | Contadores de rede, `Get-NetTCPConnection` | Achar quem está consumindo a internet: updates, sincronizações, torrents. |
| VPN ativa | `Get-NetAdapter` | VPN adiciona latência. |

---

## 🧠 Por que esses sinais
- O guia da Dell sobre bateria define desgastada abaixo de 80% e manda trocar na hora se estiver estufada.
- As estatísticas de discos da Backblaze apontam os atributos SMART 5, 187, 188, 197 e 198 como os que preveem falha.
- Em dados de assistência técnica, placa-mãe (energia e VRM) e bateria são as falhas mais comuns de notebooks.
- Não existe um banco de falhas público da Dell. Para confirmar um problema, use o **ePSA** (F12 no boot → Diagnostics) ou o SupportAssist.

> **A tendência vale mais que um número isolado.** Rode uma vez por mês: o `historico.csv` mostra se a bateria, o disco ou a temperatura estão piorando.

## ❗ Limitações
- Uma medição feita durante um jogo infla a temperatura e a RAM. Para comparar, rode com o PC parado.
- Sem o LibreHardwareMonitor, a temperatura da CPU vem do sensor ACPI da placa (aproximada), e muitos notebooks (ex.: Dell G15) nem expõem esse sensor: aí só a GPU aparece (via driver NVIDIA). Para a CPU, use `-BaixarLhm` ou deixe o LHM aberto.
- Os achados saem em português. Na skill, o Claude traduz para a sua língua e regera o painel.

## Licença
MIT
