---
name: pcdoc
description: PCdoc: check-up (anamnese) de saúde de PC/laptop Windows, com foco em Dell. Coleta bateria, temperatura, disco, RAM, programas inúteis, Wi-Fi, segurança e erros de hardware, prevê falhas e gera um painel interativo com score, riscos e soluções. Use quando pedirem diagnóstico, saúde, lentidão, previsão de defeito ou "anamnese" do computador, ou chamarem o PCdoc.
---

# PCdoc: anamnese do PC (Windows)

Objetivo: achar sinais precoces de falha antes de virar defeito, explicar o risco futuro de cada um e dizer como resolver. Responda na língua do usuário.

## Arquivos
- `scripts/pcdoc.ps1`: coletor. Ele **só lê** o sistema e usa apenas o que já vem no Windows (PowerShell 5.1, powercfg, WMI/CIM, logs de eventos, netsh). Não precisa baixar nada.
- Opcionais, para mais precisão:
  - **LibreHardwareMonitor**, para a temperatura exata da CPU. Se estiver aberto com o servidor web ligado, o script lê por ali. Se só estiver instalado, carrega a DLL dele.
  - **smartctl**, para atributos SMART detalhados.
  - **nvidia-smi**, que já vem no driver NVIDIA.
  - **Dell Command | Monitor**, para os sensores e as ventoinhas Dell.

## 1. Rodar
1. Copie `scripts/pcdoc.ps1` para uma pasta do usuário, por exemplo `Documents\PCdoc`.
2. Rode no PowerShell **como Administrador**. Sem admin funciona, mas sem SMART, sem temperatura via DLL e sem parte dos logs.
   ```
   Set-ExecutionPolicy -Scope Process Bypass -Force
   .\pcdoc.ps1            # completo, ~2-3 min
   .\pcdoc.ps1 -Rapido    # pula a busca no Windows Update e encurta os pings
   ```
3. O script gera `pcdoc_<data>.html` (o painel, que abre sozinho), além de `.json`, `.md` e `historico.csv`, tudo em `Documents\PCdoc`.
4. **Temperatura exata da CPU sem nada instalado:** pergunte ao usuário antes. Se ele aceitar, rode com `-BaixarLhm`. O script baixa o LibreHardwareMonitor portátil do GitHub oficial para `%LOCALAPPDATA%\PCdoc\LHM`. Para ler a CPU, o LHM recente precisa do driver PawnIO. Se a CPU continuar vazia, sugira instalar o LHM completo (`winget install LibreHardwareMonitor.LibreHardwareMonitor`) e deixá-lo aberto.
5. Se não for possível rodar o script, peça a saída de `powercfg /batteryreport` e de `Get-PhysicalDisk | Get-StorageReliabilityCounter` e analise com a tabela abaixo.

## 2. Idioma
- O painel segue a língua do Windows: pt, en ou es. Para forçar uma língua, use `-Idioma en-US`.
- Os textos dos achados saem em português. Se o usuário falar outra língua:
  1. Traduza `msg`, `risco` e `solucao` de cada item em `achados`, e `sugestao` em `programas_rodando.itens`, no `.json`.
  2. Salve o arquivo.
  3. Rode `.\pcdoc.ps1 -RenderJson <arquivo.json> -Idioma <cultura>`. Isso só regera o painel e não coleta nada de novo.

## 3. O que é medido → falha prevista
| Falha | Sinal precoce | Fonte | Atenção | Crítico |
|---|---|---|---|---|
| Bateria gasta ou estufada | capacidade e autonomia caindo | batteryreport: capacidade atual ÷ capacidade de fábrica, perda %/mês | abaixo de 80% ou perda acima de 2%/mês | abaixo de 60%, ou estufada |
| Placa / VRM / capacitor | desligamento súbito, erros de hardware | Kernel-Power 41, WHEA, BSOD 1001 | 1–2 desligamentos ou 10+ WHEA corrigidos | 3+ desligamentos ou WHEA fatal |
| Fonte / conector de carga | alterna tomada↔bateria, CPU limitada | Kernel-Power 105, Kernel-Processor-Power 37 | mais de 10 trocas/dia ou 1+ evento 37 | 20+ eventos 37 |
| Térmica / ventoinha | calor, throttling, **quente em repouso** | LHM, nvidia-smi, Dell DCM, ACPI | CPU ≥85 °C, GPU ≥87 °C, ou ≥65 °C / GPU ≥60 °C parado | CPU ≥95 °C, ventoinha a 0 RPM |
| SSD/HDD | erros de E/S, desgaste | HealthStatus, Wear, SMART 5/187/188/197/198, NVMe | desgaste ≥70%, menos de 10% livre | não saudável, SMART acima de 0, menos de 5% livre |
| RAM | lentidão, apps fechando | uso %, memória comprometida, teste de memória 1202 | uso ≥80%, comprometida ≥85% | uso ≥90%, erro no teste |
| Lixo / segundo plano | lentidão, boot lento | processos, inicialização, instalados (bloatware) | 15+ itens na inicialização, programas dispensáveis com RAM ≥80% | — |
| Segurança / updates / drivers | exposição, bugs | SecurityCenter2, Defender, firewall, Windows Update, PnP | 2 antivírus, update com mais de 45 dias | sem antivírus, firewall desligado |
| Wi-Fi | lag, queda | netsh (sinal, banda, padrão), ping no roteador e na internet, DNS, tráfego em segundo plano, VPN | sinal abaixo de 65%, 2,4 GHz com 5 GHz disponível, roteador acima de 30 ms | sinal abaixo de 40% |

Base: o guia da Dell sobre bateria (abaixo de 80% conta como desgastada; estufada deve ser trocada já), as estatísticas da Backblaze (SMART 5/187/188/197/198 acima de 0 preveem falha de disco) e estudos de reparo (placa-mãe e bateria são as falhas mais comuns em notebooks). Não existe banco de falhas público da Dell. Use o ePSA (F12 no boot → Diagnostics) ou o SupportAssist para confirmar.

## 4. Como interpretar
- Score = 100 − 20 × críticos − 7 × atenções. Os itens de info não descontam. A partir de 85 é Saudável, de 60 a 84 é Atenção, abaixo de 60 é Risco.
- **A tendência vale mais que o valor absoluto.** Compare com as execuções anteriores no `historico.csv`.
- Cruze os sinais:
  - Desligamento súbito com bateria ruim: provavelmente a bateria.
  - Desligamento súbito com WHEA e bateria boa: placa ou VRM.
  - Evento 37 com temperatura normal: fonte não reconhecida ou problema no conector de carga.
  - Quente em repouso: poeira, pasta seca ou ventoinha.
- Medições feitas durante um jogo inflam a temperatura e a RAM. Avise o usuário e sugira rodar de novo com o PC parado.

## 5. Resposta ao usuário (curta)
```
Score NN/100 (classe) · painel: <caminho .html>
🔴 crítico: achado → risco → ação
⚠️ atenção: achado → ação
✅ ok: áreas limpas (1 linha)
Próximo check: mensal (semanal se Risco)
```
Ações comuns: backup imediato (disco), liberar espaço no C:, trocar a bateria, limpar e trocar a pasta térmica, desativar programas na inicialização, desinstalar bloatware, atualizar BIOS e drivers, testar com fonte original, rodar o ePSA, acionar a garantia (a Service Tag está no JSON).

Ofereça salvar o resumo nas notas do usuário (Obsidian ou Notion, por exemplo), se ele usar.
