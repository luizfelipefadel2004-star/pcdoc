<#
  PCdoc (pcdoc.ps1) v2.1 — check-up/anamnese de saúde de laptop Windows (foco Dell, funciona em qualquer marca)
  Uso (PowerShell como Administrador):
    Set-ExecutionPolicy -Scope Process Bypass -Force
    .\pcdoc.ps1 [-Dias 30] [-Saida "$env:USERPROFILE\Documents\PCdoc"] [-Rapido] [-NaoAbrir] [-LhmPath <pasta ou dll>]
  Saída: pcdoc_<data>.html (painel interativo) + .json + .md + historico.csv
  Só leitura: não altera nada no sistema (exceto -BaixarLhm, que baixa o LibreHardwareMonitor portátil para %LOCALAPPDATA%\PCdoc).
  Idioma: o painel segue a língua do Windows (pt/en/es). Outras línguas: traduza o .json e rode -RenderJson <arquivo.json>.
  Temperatura de CPU/GPU: opcional, via LibreHardwareMonitor (servidor web local, biblioteca LibreHardwareMonitorLib.dll ou WMI).
#>
param(
  [int]$Dias = 30,
  [string]$Saida = "$env:USERPROFILE\Documents\PCdoc",
  [switch]$Rapido,      # pula busca no Windows Update e encurta testes de rede
  [switch]$NaoAbrir,    # não abre o painel no navegador ao final
  [string]$LhmPath = '',
  [switch]$BaixarLhm,   # baixa o LibreHardwareMonitor portátil (só com consentimento do usuário)
  [string]$RenderJson = '',  # só regera o painel a partir de um .json (ex.: traduzido)
  [string]$Idioma = (Get-UICulture).Name
)
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
New-Item -ItemType Directory -Force -Path $Saida | Out-Null
$ts      = Get-Date -Format 'yyyy-MM-dd_HHmm'
$desde   = (Get-Date).AddDays(-$Dias)
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$R = [ordered]@{ versao = '2.1'; idioma = $Idioma; coletado_em = (Get-Date).ToString('s'); admin = $isAdmin; janela_dias = $Dias }
$achados = New-Object System.Collections.ArrayList
# sev: 0 info, 1 atenção, 2 crítico
function Add-Achado($area, $sev, $msg, $solucao = '') { [void]$achados.Add([pscustomobject]@{ area = $area; sev = [int]$sev; msg = $msg; solucao = $solucao }) }
function Step($t) { Write-Host "  · $t" -ForegroundColor DarkGray }
Write-Host "PCdoc v2.1 — coletando..." -ForegroundColor Cyan
if (-not $RenderJson) {

# ======================= 1. Sistema =======================
Step 'sistema'
$cs   = Get-CimInstance Win32_ComputerSystem
$bios = Get-CimInstance Win32_BIOS
$os   = Get-CimInstance Win32_OperatingSystem
$cpu  = Get-CimInstance Win32_Processor | Select-Object -First 1
$uptimeH = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalHours, 1)
$R.sistema = [ordered]@{
  fabricante = $cs.Manufacturer; modelo = $cs.Model; servicetag = $bios.SerialNumber
  cpu = "$($cpu.Name)".Trim(); nucleos = $cpu.NumberOfCores; threads = $cpu.NumberOfLogicalProcessors
  bios = $bios.SMBIOSBIOSVersion; bios_data = $(if ($bios.ReleaseDate) { $bios.ReleaseDate.ToString('yyyy-MM-dd') })
  so = "$($os.Caption) $($os.BuildNumber)"; instalado = $(if ($os.InstallDate) { $os.InstallDate.ToString('yyyy-MM-dd') })
  uptime_h = $uptimeH; ram_gb = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
}
if ($bios.ReleaseDate -and $bios.ReleaseDate -lt (Get-Date).AddYears(-2)) {
  Add-Achado 'BIOS' 1 "BIOS de $($bios.ReleaseDate.ToString('yyyy-MM'))" 'Atualizar BIOS pelo SupportAssist ou site do fabricante (corrige carga, térmica e estabilidade). Com carregador ligado.'
}
if ($uptimeH -gt 168) {
  Add-Achado 'Sistema' 1 "Ligado há $([math]::Round($uptimeH/24,1)) dias sem reiniciar" 'Reiniciar (não só desligar: o Início Rápido mantém o kernel). Libera memória e aplica updates.'
}

# ======================= 2. Bateria =======================
Step 'bateria'
$xml = Join-Path $env:TEMP "batt_$ts.xml"
powercfg /batteryreport /xml /output $xml | Out-Null
if (Test-Path $xml) {
  [xml]$b = Get-Content $xml
  $bat = @($b.BatteryReport.Batteries.Battery)[0]
  if ($bat) {
    $des = [double]$bat.DesignCapacity; $fcc = [double]$bat.FullChargeCapacity
    $saude = if ($des -gt 0) { [math]::Round(100 * $fcc / $des, 1) } else { $null }
    $ciclos = if ([int]$bat.CycleCount -gt 0) { [int]$bat.CycleCount } else { $null }
    $R.bateria = [ordered]@{ fabricante = $bat.Manufacturer; quimica = $bat.Chemistry; design_mWh = $des; atual_mWh = $fcc; saude_pct = $saude; ciclos = $ciclos }
    $le = $b.BatteryReport.RuntimeEstimates
    if ($le) { $R.bateria.autonomia_atual = $le.FullChargeCapacity.ActiveRuntime; $R.bateria.autonomia_design = $le.DesignCapacity.ActiveRuntime }
    $hist = @($b.BatteryReport.History.HistoryEntry) | Where-Object { [double]$_.FullChargeCapacity -gt 0 }
    if ($hist.Count -ge 2) {
      $h0 = $hist[0]; $h1 = $hist[-1]
      $meses = [math]::Max(1, ((([datetime]$h1.EndDate) - ([datetime]$h0.StartDate)).TotalDays / 30))
      $R.bateria.perda_pct_mes = [math]::Round(100 * ([double]$h0.FullChargeCapacity - [double]$h1.FullChargeCapacity) / $des / $meses, 2)
    }
    if ($saude -lt 60)     { Add-Achado 'Bateria' 2 "Saúde $saude% (<60%)" 'Trocar bateria (peça original). Checar estufamento: touchpad levantado, tampa empenada. Estufada = parar de usar.' }
    elseif ($saude -lt 80) { Add-Achado 'Bateria' 1 "Saúde $saude% (<80%, critério Dell de desgaste)" 'Ainda usável. Ativar modo de carga "Uso principalmente na tomada" (Dell Power Manager/BIOS) p/ frear desgaste. Checar estufamento.' }
    if ($ciclos -gt 500) { Add-Achado 'Bateria' 1 "$ciclos ciclos (>500)" 'Desgaste por uso; planejar troca.' }
    if ($R.bateria.perda_pct_mes -gt 2) { Add-Achado 'Bateria' 1 "Perdendo $($R.bateria.perda_pct_mes)%/mês" 'Evitar 100% na tomada e calor; ativar limite de carga.' }
  } else { $R.bateria = 'sem bateria'; Add-Achado 'Bateria' 2 'Bateria não detectada' 'Verificar conector interno / bateria morta.' }
  Remove-Item $xml -Force
}

# ======================= 3. Energia / fonte / DC-in =======================
Step 'energia'
$evPw = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; StartTime = $desde }
$k41  = @($evPw | Where-Object Id -eq 41).Count
$k105 = @($evPw | Where-Object Id -eq 105).Count
$thr  = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Processor-Power'; Id = 37; StartTime = $desde }).Count
$R.energia = [ordered]@{ kernel_power_41 = $k41; trocas_fonte_105 = $k105; cpu_limitada_firmware_37 = $thr }
$solKP = 'Rodar ePSA (F12 no boot → Diagnostics). Se repetir com bateria boa: placa/VRM → assistência.'
if ($k41 -ge 3)     { Add-Achado 'Energia' 2 "$k41 desligamentos inesperados (Kernel-Power 41)" $solKP }
elseif ($k41 -ge 1) { Add-Achado 'Energia' 1 "$k41 desligamento(s) inesperado(s)" $solKP }
if ($k105 / [math]::Max(1, $Dias) -gt 10) { Add-Achado 'Energia' 1 "$k105 trocas tomada↔bateria em $Dias d" 'Mexer no cabo com PC ligado: se alternar, conector DC-in ou cabo da fonte com mau contato.' }
$solThr = 'Usar fonte original de potência correta; checar se a BIOS reconhece o carregador; limpar ventoinhas.'
if ($thr -ge 20)    { Add-Achado 'Térmica/Energia' 2 "$thr eventos de CPU limitada pelo firmware" $solThr }
elseif ($thr -ge 1) { Add-Achado 'Térmica/Energia' 1 "$thr evento(s) de CPU limitada pelo firmware" $solThr }

# ======================= 4. Térmica (opcional: LibreHardwareMonitor) =======================
Step 'térmica'
$tz = Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature
$temps = @($tz | ForEach-Object { [math]::Round($_.CurrentTemperature / 10 - 273.15, 1) })
$lhm = $null; $lhmFonte = $null
# 4a. servidor web do LHM aberto (Options > Remote Web Server)
$lhmJson = $null
try { $lhmJson = Invoke-RestMethod 'http://localhost:8085/data.json' -TimeoutSec 3 } catch {}
if ($lhmJson) {
  $num = { param($t) if ("$t" -match '([-\d]+(?:[.,]\d+)?)') { [double]($matches[1] -replace ',', '.') } }
  $lista = New-Object System.Collections.ArrayList
  $walk = { param($n, $hw)
    foreach ($c in $n.Children) {
      $h = if ($c.ImageURL -match 'cpu|nvidia|ati|intel|hdd|ram|mainboard|chip|fan') { $c.Text } else { $hw }
      if ($c.Type -in 'Temperature', 'Fan' -and $c.Text -notmatch 'Distance to TjMax|Limit|Resolution|Warning|Critical') {
        [void]$lista.Add([pscustomobject]@{ Name = "$h / $($c.Text)"; SensorType = $c.Type; Value = (& $num $c.Value); Max = (& $num $c.Max) })
      }
      & $walk $c $h
    }
  }
  & $walk $lhmJson ''
  if ($lista.Count) { $lhm = $lista; $lhmFonte = 'web' }
}
# 4a2. download opcional do LHM portátil (-BaixarLhm)
if ($BaixarLhm -and -not $lhm -and $isAdmin) {
  $dest = "$env:LOCALAPPDATA\PCdoc\LHM"
  if (-not (Get-ChildItem $dest -Recurse -Filter LibreHardwareMonitorLib.dll)) {
    try {
      [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
      $rel = Invoke-RestMethod 'https://api.github.com/repos/LibreHardwareMonitor/LibreHardwareMonitor/releases/latest' -Headers @{ 'User-Agent' = 'pcdoc-ps' }
      $asset = @($rel.assets | Where-Object { $_.name -match '\.zip$' }) | Sort-Object { if ($_.name -match 'net4|NET\.?4') { 0 } elseif ($_.name -match 'NET\.?\d') { 2 } else { 1 } } | Select-Object -First 1
      New-Item -ItemType Directory -Force -Path $dest | Out-Null
      $zip = Join-Path $env:TEMP $asset.name
      Invoke-WebRequest $asset.browser_download_url -OutFile $zip -UseBasicParsing
      Unblock-File $zip; Expand-Archive $zip $dest -Force; Remove-Item $zip -Force
      $R.termica_lhm_baixado = "$($rel.tag_name) $($asset.name)"
    } catch { $R.termica_erro_download = $_.Exception.Message }
  }
  if (-not $LhmPath) { $LhmPath = (Get-ChildItem $dest -Recurse -Filter LibreHardwareMonitorLib.dll | Select-Object -First 1).FullName }
}
# 4b. biblioteca LibreHardwareMonitorLib.dll sem abrir o programa (precisa admin + driver PawnIO)
if (-not $lhm -and $isAdmin) {
  $dll = $null
  if ($LhmPath) { $dll = if ($LhmPath -like '*.dll') { $LhmPath } else { Join-Path $LhmPath 'LibreHardwareMonitorLib.dll' } }
  if (-not ($dll -and (Test-Path $dll))) {
    $dll = @("$PSScriptRoot\LibreHardwareMonitorLib.dll") + @(Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\LibreHardwareMonitor*", "$env:ProgramFiles\LibreHardwareMonitor*", "${env:ProgramFiles(x86)}\LibreHardwareMonitor*", "$env:LOCALAPPDATA\Programs\LibreHardwareMonitor*" -Recurse -Filter LibreHardwareMonitorLib.dll | ForEach-Object FullName) |
      Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
  }
  if ($dll) {
    try {
      [void][Reflection.Assembly]::LoadFrom($dll)
      $pc = New-Object LibreHardwareMonitor.Hardware.Computer
      $pc.IsCpuEnabled = $true; $pc.IsGpuEnabled = $true; $pc.IsMotherboardEnabled = $true; $pc.IsStorageEnabled = $true; $pc.IsMemoryEnabled = $true; $pc.IsControllerEnabled = $true
      $pc.Open()
      $lista = New-Object System.Collections.ArrayList
      for ($i = 0; $i -lt 3; $i++) { foreach ($hw in $pc.Hardware) { $hw.Update(); foreach ($sh in $hw.SubHardware) { $sh.Update() } }; Start-Sleep -Milliseconds 700 }
      foreach ($hw in $pc.Hardware) {
        foreach ($s in @($hw.Sensors) + @($hw.SubHardware | ForEach-Object { $_.Sensors })) {
          $t = "$($s.SensorType)"
          if ($t -in 'Temperature', 'Fan' -and $s.Value -ne $null -and $s.Name -notmatch 'Distance to TjMax|Limit|Resolution|Warning|Critical') {
            [void]$lista.Add([pscustomobject]@{ Name = "$($hw.Name) / $($s.Name)"; SensorType = $t; Value = [math]::Round([double]$s.Value, 1); Max = [math]::Round([double]$s.Max, 1) })
          }
        }
      }
      $pc.Close()
      if ($lista.Count) { $lhm = $lista; $lhmFonte = 'lib' }
    } catch { $R.termica_erro_lib = $_.Exception.Message }
  }
}
# 4c. WMI (LHM/OHM antigos)
if (-not $lhm) {
  $w = Get-CimInstance -Namespace root/LibreHardwareMonitor -ClassName Sensor
  if (-not $w) { $w = Get-CimInstance -Namespace root/OpenHardwareMonitor -ClassName Sensor }
  if ($w) { $lhm = @($w | Where-Object { $_.SensorType -in 'Temperature', 'Fan' } | Select-Object Name, SensorType, Value, Max); $lhmFonte = 'wmi' }
}
$R.termica = [ordered]@{ fonte = $lhmFonte; acpi_c = $temps }
$solT = 'Limpar saídas de ar/ventoinhas (ar comprimido) e trocar pasta térmica; usar base elevada; perfil térmico "Equilibrado" no Dell Power Manager.'
$cpuT = $null; $gpuT = $null
if ($lhm) {
  $R.termica.sensores = @($lhm)
  $T = @($lhm | Where-Object SensorType -eq 'Temperature')
  $cpuT    = ($T | Where-Object { $_.Name -match 'CPU Package|Tctl' } | Measure-Object Value -Maximum).Maximum
  if (-not $cpuT) { $cpuT = ($T | Where-Object { $_.Name -match 'CPU|Core' } | Measure-Object Value -Maximum).Maximum }
  $cpuTMax = ($T | Where-Object { $_.Name -match 'CPU Package|Tctl' } | Measure-Object Max -Maximum).Maximum
  $gpuT    = ($T | Where-Object { $_.Name -match 'GPU Core' } | Measure-Object Value -Maximum).Maximum
  $gpuHot  = ($T | Where-Object { $_.Name -match 'GPU Hot Spot' } | Measure-Object Value -Maximum).Maximum
  $R.termica.cpu_c = $cpuT; $R.termica.cpu_max_sessao_c = $cpuTMax; $R.termica.gpu_c = $gpuT; $R.termica.gpu_hotspot_c = $gpuHot
  $fans = @($lhm | Where-Object SensorType -eq 'Fan')
  if (-not $fans.Count) { $R.termica.obs_fan = 'Ventoinhas não expostas pelo EC (comum em Dell): checar no ePSA/F12' }
  if ($cpuT -ge 95)     { Add-Achado 'Térmica' 2 "CPU $cpuT °C" $solT }
  elseif ($cpuT -ge 85) { Add-Achado 'Térmica' 1 "CPU $cpuT °C" $solT }
  if ($gpuT -ge 87)     { Add-Achado 'Térmica' 1 "GPU $gpuT °C (hotspot $gpuHot °C)" $solT }
  if ($fans.Count -gt 0 -and ($fans | Measure-Object Max -Maximum).Maximum -eq 0) { Add-Achado 'Ventoinha' 2 'Ventoinha nunca girou (0 RPM)' 'Ventoinha travada/queimada: assistência antes de superaquecer.' }
} else {
  $R.termica.obs = 'Sem LibreHardwareMonitor: usando só sensores nativos (menos precisos para a CPU).'
}
# 4d. fontes nativas, sem instalar nada
$fontesT = New-Object System.Collections.ArrayList
if ($lhmFonte) { [void]$fontesT.Add([pscustomobject]@{ fonte = "LibreHardwareMonitor ($lhmFonte)"; alvo = 'CPU/GPU/RAM/SSD'; c = $cpuT; confiabilidade = 'alta' }) }
$tzp = @(Get-CimInstance Win32_PerfFormattedData_Counters_ThermalZoneInformation | Where-Object { $_.Temperature -gt 0 } | ForEach-Object { [math]::Round($(if ($_.HighPrecisionTemperature) { $_.HighPrecisionTemperature / 10 } else { $_.Temperature }) - 273.15, 1) })
if ($tzp.Count) { $temps = @($temps) + $tzp; $R.termica.acpi_c = $temps }
if ($temps.Count) { [void]$fontesT.Add([pscustomobject]@{ fonte = 'Zona térmica ACPI (Windows)'; alvo = 'placa/chassi (aproxima a CPU)'; c = ($temps | Measure-Object -Maximum).Maximum; confiabilidade = 'média' }) }
$nvsmi = @("$env:SystemRoot\System32\nvidia-smi.exe", "$env:ProgramFiles\NVIDIA Corporation\NVSMI\nvidia-smi.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
$gpuNv = $null
if ($nvsmi) {
  $o = & $nvsmi --query-gpu=name,temperature.gpu,utilization.gpu,power.draw --format=csv,noheader,nounits 2>$null | Select-Object -First 1
  if ($o) { $f = $o -split ',\s*'; $gpuNv = [double]$f[1]; $R.termica.gpu_nvidia = [ordered]@{ nome = $f[0]; c = $gpuNv; uso_pct = $f[2]; watts = $f[3] }
    [void]$fontesT.Add([pscustomobject]@{ fonte = 'nvidia-smi (driver NVIDIA)'; alvo = "GPU $($f[0])"; c = $gpuNv; confiabilidade = 'alta' }) }
}
$dcm = @(Get-CimInstance -Namespace root/dcim/sysman -ClassName DCIM_NumericSensor | Where-Object { $_.SensorType -in 2, 5 })
if ($dcm.Count) {
  $R.termica.dell_sensores = @($dcm | ForEach-Object { [pscustomobject]@{ nome = $_.ElementName; tipo = $(if ($_.SensorType -eq 2) { 'Temperature' } else { 'Fan' }); valor = [math]::Round($_.CurrentReading * [math]::Pow(10, [int]$_.UnitModifier), 1) } })
  $dT = ($R.termica.dell_sensores | Where-Object tipo -eq 'Temperature' | Measure-Object valor -Maximum).Maximum
  [void]$fontesT.Add([pscustomobject]@{ fonte = 'Dell Command | Monitor'; alvo = 'sensores Dell (CPU/ventoinhas)'; c = $dT; confiabilidade = 'alta' })
  if (-not $lhm) { $fz = @($R.termica.dell_sensores | Where-Object tipo -eq 'Fan'); if ($fz.Count -and ($fz | Measure-Object valor -Maximum).Maximum -eq 0 -and $dT -ge 60) { Add-Achado 'Ventoinha' 2 'Ventoinha parada com sistema quente' 'Ventoinha travada/queimada: assistência antes de superaquecer.' } }
}
$R.termica.fontes = $fontesT
# 4e. calor em repouso: PC quente sem carga = poeira/pasta/ventoinha (CPU e GPU costumam dividir o mesmo dissipador)
$cpuLoad = @(1..3 | ForEach-Object { (Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'").PercentProcessorTime; Start-Sleep -Milliseconds 700 } | Where-Object { $_ -ne $null })
$cpuLoad = if ($cpuLoad.Count) { [math]::Round(($cpuLoad | Measure-Object -Average).Average, 0) } else { $null }
$gpuUso = if ($R.termica.gpu_nvidia) { [double]$R.termica.gpu_nvidia.uso_pct } else { $null }
$R.termica.cpu_carga_pct = $cpuLoad
$emRepouso = ($cpuLoad -ne $null -and $cpuLoad -lt 35) -and ($gpuUso -eq $null -or $gpuUso -lt 15)
$R.termica.em_repouso = $emRepouso
if ($emRepouso) {
  $refs = @()
  if ($cpuT) { $refs += [pscustomobject]@{ n = 'CPU'; c = $cpuT } }
  if ($gpuNv -ne $null -and $gpuNv -gt 30) { $refs += [pscustomobject]@{ n = 'GPU'; c = $gpuNv } }   # <=30 °C: dGPU acabou de acordar (Optimus), não conta
  if (-not $refs.Count -and $temps.Count) { $refs += [pscustomobject]@{ n = 'placa'; c = ($temps | Measure-Object -Maximum).Maximum } }
  $q = $refs | Sort-Object c -Descending | Select-Object -First 1
  if ($q) {
    $lim1 = if ($q.n -eq 'CPU') { 65 } elseif ($q.n -eq 'GPU') { 60 } else { 65 }
    $R.termica.repouso_c = $q.c; $R.termica.repouso_ref = $q.n
    $solR = 'Quente sem esforço = poeira nas saídas de ar, pasta térmica seca ou ventoinha fraca. Limpar e trocar a pasta; checar se algum processo está usando CPU/GPU escondido.'
    if ($q.c -ge $lim1 + 15) { Add-Achado 'Térmica' 2 "Quente em repouso: $($q.n) $($q.c) °C com CPU $cpuLoad%$(if ($gpuUso -ne $null) { " / GPU $gpuUso%" })" $solR }
    elseif ($q.c -ge $lim1)  { Add-Achado 'Térmica' 1 "Morno em repouso: $($q.n) $($q.c) °C com CPU $cpuLoad%$(if ($gpuUso -ne $null) { " / GPU $gpuUso%" })" $solR }
  }
}
if (-not $lhm) {
  if ($gpuNv -ne $null) { $gpuT = $gpuNv; $R.termica.gpu_c = $gpuNv; if ($gpuNv -ge 87) { Add-Achado 'Térmica' 1 "GPU $gpuNv °C" $solT } }
  if ($dT) { $cpuT = $dT; $R.termica.cpu_c = $dT; if ($dT -ge 95) { Add-Achado 'Térmica' 2 "CPU $dT °C (Dell)" $solT } elseif ($dT -ge 85) { Add-Achado 'Térmica' 1 "CPU $dT °C (Dell)" $solT } }
  elseif ($temps.Count) { $R.termica.cpu_aprox_c = ($temps | Measure-Object -Maximum).Maximum }
  if (-not $dT) { Add-Achado 'Térmica' 0 "Temperatura exata da CPU não medida$(if ($R.termica.cpu_aprox_c) { " (sensor da placa: $($R.termica.cpu_aprox_c) °C)" })" 'Para leitura exata: instalar o LibreHardwareMonitor (winget install LibreHardwareMonitor.LibreHardwareMonitor) ou rodar com -BaixarLhm, como Administrador.' }
}
$tMax = ($temps | Measure-Object -Maximum).Maximum
if ($tMax -ge 90) { Add-Achado 'Térmica' 2 "Zona térmica ACPI $tMax °C" 'Limpeza + pasta térmica.' } elseif ($tMax -ge 80) { Add-Achado 'Térmica' 1 "Zona térmica ACPI $tMax °C" 'Limpeza preventiva.' }
# desempenho do processador (independe do idioma do Windows)
$perf = @(1..3 | ForEach-Object { (Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -Filter "Name='_Total'").PercentProcessorPerformance; Start-Sleep -Milliseconds 800 } | Where-Object { $_ -ne $null })
if ($perf.Count) { $R.termica.cpu_perf_pct_media = [math]::Round(($perf | Measure-Object -Average).Average, 0) }

# ======================= 5. RAM, processos, inicialização =======================
Step 'memória e processos'
$memPerf = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory
$ramUso  = [math]::Round(100 * (1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize), 0)
$pf      = Get-CimInstance Win32_PageFileUsage
$R.memoria = [ordered]@{
  uso_pct = $ramUso
  livre_gb = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
  commit_pct = $memPerf.PercentCommittedBytesInUse
  commit_gb = [math]::Round($memPerf.CommittedBytes / 1GB, 1); commit_limite_gb = [math]::Round($memPerf.CommitLimit / 1GB, 1)
  pagefile_uso_mb = ($pf | Measure-Object CurrentUsage -Sum).Sum; pagefile_pico_mb = ($pf | Measure-Object PeakUsage -Sum).Sum; pagefile_tam_mb = ($pf | Measure-Object AllocatedBaseSize -Sum).Sum
  paginas_s = $memPerf.PagesPersec
}
if ($ramUso -ge 90)     { Add-Achado 'RAM' 2 "RAM $ramUso% em uso" 'Fechar programas pesados (ver lista de processos); considerar upgrade de RAM.' }
elseif ($ramUso -ge 80) { Add-Achado 'RAM' 1 "RAM $ramUso% em uso" 'Fechar abas/programas ociosos; reduzir apps na inicialização.' }
if ($memPerf.PercentCommittedBytesInUse -ge 85) { Add-Achado 'RAM' 1 "Memória comprometida $($memPerf.PercentCommittedBytesInUse)% do limite" 'Pouca folga: risco de travar/fechar apps. Fechar programas ou ampliar RAM/arquivo de paginação.' }
if ($R.sistema.ram_gb -lt 7.5) { Add-Achado 'RAM' 1 "Só $($R.sistema.ram_gb) GB de RAM" 'Para Windows 11 + navegador, 16 GB é o recomendado.' }

$nlog = [math]::Max(1, [int]$cpu.NumberOfLogicalProcessors)
$null = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process; Start-Sleep -Milliseconds 1500
$pp = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process | Where-Object { $_.Name -notin '_Total', 'Idle' }
$R.processos = [ordered]@{
  top_cpu = @($pp | Sort-Object PercentProcessorTime -Descending | Select-Object -First 8 | ForEach-Object { [pscustomobject]@{ nome = $_.Name; cpu_pct = [math]::Round($_.PercentProcessorTime / $nlog, 1); ram_mb = [math]::Round($_.WorkingSetPrivate / 1MB, 0) } })
  top_ram = @(Get-Process | Group-Object ProcessName | ForEach-Object { [pscustomobject]@{ nome = $_.Name; ram_mb = [math]::Round((($_.Group | Measure-Object WorkingSet64 -Sum).Sum) / 1MB, 0); instancias = $_.Count } } | Sort-Object ram_mb -Descending | Select-Object -First 8)
  total = @(Get-Process).Count
}
$cpuHog = @($R.processos.top_cpu | Where-Object { $_.cpu_pct -ge 25 -and $_.nome -notmatch '^(System|Interrupts|dwm|powershell|pwsh|WmiPrvSE)' })
foreach ($p in $cpuHog) { Add-Achado 'Processos' 1 "$($p.nome) usando $($p.cpu_pct)% da CPU agora" 'Se não for algo que você abriu: fechar, desinstalar ou desativar na inicialização.' }

# inicialização (ativos, respeitando os desativados no Gerenciador de Tarefas)
$disabled = @{}
foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32') {
  $p = Get-ItemProperty $k
  if ($p) { foreach ($n in $p.PSObject.Properties) { if ($n.Value -is [byte[]] -and $n.Value[0] -ne 2 -and $n.Value[0] -ne 6) { $disabled[$n.Name] = $true } } }
}
$startup = @(Get-CimInstance Win32_StartupCommand | Where-Object { -not $disabled[$_.Name] -and -not $disabled["$($_.Name).lnk"] -and $_.Location -notmatch '^HKU\\S-1-5-(18|19|20)\\' } | ForEach-Object { [pscustomobject]@{ nome = $_.Name; comando = $_.Command; local = $(if ($_.Location -match 'Startup') { 'Pasta Inicializar' } elseif ($_.Location -match '^HKLM') { 'Sistema' } else { 'Usuário' }) } })
$R.inicializacao = [ordered]@{ ativos = $startup.Count; itens = $startup }
if ($startup.Count -ge 15)    { Add-Achado 'Inicialização' 1 "$($startup.Count) programas abrem com o Windows" 'Gerenciador de Tarefas → Aplicativos de inicialização: desativar o que não é essencial.' }
elseif ($startup.Count -ge 8) { Add-Achado 'Inicialização' 0 "$($startup.Count) programas abrem com o Windows" 'Revisar no Gerenciador de Tarefas → Aplicativos de inicialização.' }

# ======================= 6. Programas instalados / bloatware =======================
Step 'programas instalados'
$regs = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
$inst = @(Get-ItemProperty $regs | Where-Object { $_.DisplayName -and -not $_.SystemComponent } | Select-Object DisplayName, Publisher, DisplayVersion, InstallDate | Sort-Object DisplayName -Unique)
$appx = @(Get-AppxPackage | Select-Object -ExpandProperty Name)
$bloat = [ordered]@{
  'Trial/antivírus de fábrica' = 'McAfee|Norton|WebAdvisor|Avast|AVG |Avira|TotalAV|Total AV|Segurazo|ByteFence'
  'Otimizador/limpador (PUP)'  = 'Driver ?Booster|Driver ?Easy|DriverPack|Advanced ?SystemCare|PC ?Cleaner|Reimage|Restoro|Fortect|WinZip (Driver|System)|Wise Care|Glary|IObit|PC App Store|OneLaunch|Wave Browser|WebDiscover|Shift Browser'
  'Jogos/apps promocionais'    = 'WildTangent|CandyCrush|BubbleWitch|FarmVille|HiddenCity|RoyalRevolt|Booking\.com|ExpressVPN|Disney|TikTok|AmazonAssistant'
  'Toolbars/adware'            = 'Toolbar|Conduit|Babylon|Ask\.com|Search Protect|Hola '
}
$achBloat = New-Object System.Collections.ArrayList
foreach ($cat in $bloat.Keys) {
  $rx = $bloat[$cat]
  foreach ($i in $inst) { if ($i.DisplayName -match $rx) { [void]$achBloat.Add([pscustomobject]@{ categoria = $cat; nome = $i.DisplayName }) } }
  foreach ($a in $appx) { if ($a -match $rx) { [void]$achBloat.Add([pscustomobject]@{ categoria = $cat; nome = $a }) } }
}
$achBloat = @($achBloat | Sort-Object nome -Unique)
$recentes = @($inst | Where-Object { $_.InstallDate -match '^\d{8}$' } | Where-Object { [datetime]::ParseExact($_.InstallDate, 'yyyyMMdd', $null) -gt (Get-Date).AddDays(-30) } | Select-Object -ExpandProperty DisplayName)
$R.programas = [ordered]@{ instalados = $inst.Count; suspeitos = $achBloat; recentes_30d = $recentes }
if ($achBloat.Count) {
  $sev = if (@($achBloat | Where-Object { $_.categoria -match 'PUP|adware' }).Count -or $achBloat.Count -ge 4) { 1 } else { 0 }
  Add-Achado 'Bloatware' $sev "$($achBloat.Count) programa(s) dispensável(is): $(($achBloat | Select-Object -First 5 -ExpandProperty nome) -join ', ')" 'Configurações → Apps → Desinstalar. Antivírus de fábrica: usar a ferramenta de remoção do fabricante (ex.: MCPR p/ McAfee). Otimizadores e “driver updaters” não são necessários.'
}

# ======================= 7. Segurança =======================
Step 'segurança'
$avs = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct | ForEach-Object {
    $h = '{0:X6}' -f [int]$_.productState
    [pscustomobject]@{ nome = $_.displayName; ativo = ($h.Substring(2, 2) -in '10', '11'); atualizado = ($h.Substring(4, 2) -eq '00') } })
$mp = Get-MpComputerStatus
$fw = @(Get-NetFirewallProfile | ForEach-Object { [pscustomobject]@{ perfil = $_.Name; ativo = [bool]$_.Enabled } })
$R.seguranca = [ordered]@{ antivirus = $avs; defender_tempo_real = $mp.RealTimeProtectionEnabled; defender_assinatura_dias = $mp.AntivirusSignatureAge; firewall = $fw }
$avOn = @($avs | Where-Object ativo)
if ($avs.Count -and $avOn.Count -eq 0) { Add-Achado 'Segurança' 2 'Nenhum antivírus ativo' 'Segurança do Windows → Proteção contra vírus → ativar Proteção em tempo real.' }
if ($avOn.Count -gt 1) { Add-Achado 'Segurança' 1 "$($avOn.Count) antivírus ativos ao mesmo tempo ($(($avOn | ForEach-Object nome) -join ', '))" 'Manter só um (o Defender basta): dois brigam e deixam o PC lento.' }
if (@($avs | Where-Object { $_.ativo -and -not $_.atualizado }).Count) { Add-Achado 'Segurança' 1 'Antivírus desatualizado' 'Atualizar definições.' }
if ($mp -and $mp.RealTimeProtectionEnabled -and $mp.AntivirusSignatureAge -gt 7) { Add-Achado 'Segurança' 1 "Definições do Defender com $($mp.AntivirusSignatureAge) dias" 'Windows Update → Verificar atualizações.' }
$fwOff = @($fw | Where-Object { -not $_.ativo })
if ($fwOff.Count) { Add-Achado 'Segurança' 2 "Firewall desligado: $(($fwOff | ForEach-Object perfil) -join ', ')" 'Segurança do Windows → Firewall → ativar todos os perfis.' }

# ======================= 8. Windows Update e drivers =======================
Step 'Windows Update e drivers'
$hf = Get-HotFix | Where-Object InstalledOn | Sort-Object InstalledOn -Descending | Select-Object -First 1
$rebootPend = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
$R.atualizacoes = [ordered]@{ ultimo_update = $(if ($hf) { $hf.InstalledOn.ToString('yyyy-MM-dd') }); reinicio_pendente = $rebootPend; pendentes = $null }
if (-not $Rapido) {
  Step 'buscando updates pendentes (até 90 s)'
  $job = Start-Job { try { $s = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher(); $r = $s.Search("IsInstalled=0 and IsHidden=0 and Type='Software'"); @($r.Updates | ForEach-Object { $_.Title }) } catch { 'ERRO' } }
  if (Wait-Job $job -Timeout 90) { $up = @(Receive-Job $job | ForEach-Object { "$_" }); if ($up -notcontains 'ERRO') { $R.atualizacoes.pendentes = $up } }
  Remove-Job $job -Force
}
if ($hf -and $hf.InstalledOn -lt (Get-Date).AddDays(-45)) { Add-Achado 'Atualizações' 1 "Último update instalado em $($hf.InstalledOn.ToString('yyyy-MM-dd'))" 'Configurações → Windows Update → Verificar atualizações.' }
if ($rebootPend) { Add-Achado 'Atualizações' 1 'Reinício pendente para concluir atualizações' 'Reiniciar o PC.' }
$nPend = @($R.atualizacoes.pendentes).Count
if ($R.atualizacoes.pendentes -and $nPend -ge 1) { Add-Achado 'Atualizações' $(if ($nPend -ge 5) { 1 } else { 0 }) "$nPend atualização(ões) pendente(s)" 'Windows Update → Baixar e instalar (inclui drivers opcionais).' }

$probDev = @(Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -and $_.ConfigManagerErrorCode -notin 0, 22, 45 } | ForEach-Object { [pscustomobject]@{ nome = $_.Name; codigo = $_.ConfigManagerErrorCode } })
$drv = @(Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceClass -in 'DISPLAY', 'NET', 'MEDIA', 'BLUETOOTH' -and $_.DriverDate } | ForEach-Object {
    [pscustomobject]@{ dispositivo = $_.DeviceName; classe = $_.DeviceClass; versao = $_.DriverVersion; data = $_.DriverDate.ToString('yyyy-MM-dd'); idade_anos = [math]::Round(((Get-Date) - $_.DriverDate).TotalDays / 365, 1) } } | Sort-Object dispositivo -Unique)
$R.drivers = [ordered]@{ com_problema = $probDev; principais = $drv }
if ($probDev.Count) { Add-Achado 'Drivers' 1 "$($probDev.Count) dispositivo(s) com erro: $(($probDev | Select-Object -First 3 | ForEach-Object nome) -join ', ')" 'Gerenciador de Dispositivos → atualizar/reinstalar driver (site do fabricante pela Service Tag).' }
$oldDrv = @($drv | Where-Object { $_.idade_anos -ge 3 -and $_.dispositivo -notmatch 'Microsoft|WAN Miniport|Virtual|Kernel Debug|Remote NDIS|Bluetooth Device \(' })
if ($oldDrv.Count) { Add-Achado 'Drivers' 0 "$($oldDrv.Count) driver(s) com 3+ anos: $(($oldDrv | Select-Object -First 3 | ForEach-Object dispositivo) -join ', ')" 'SupportAssist ou site do fabricante (Service Tag) → Drivers. GPU: app NVIDIA/AMD.' }

# ======================= 9. Armazenamento =======================
Step 'armazenamento'
$discos = @()
foreach ($pd in Get-PhysicalDisk) {
  $rc = $pd | Get-StorageReliabilityCounter
  $discos += [ordered]@{ nome = $pd.FriendlyName; tipo = "$($pd.MediaType)"; bus = "$($pd.BusType)"; saude = "$($pd.HealthStatus)"; tam_gb = [math]::Round($pd.Size / 1GB, 0)
    temp_c = $rc.Temperature; desgaste_pct = $rc.Wear; horas = $rc.PowerOnHours; erros_leitura_nc = $rc.ReadErrorsUncorrected; erros_escrita_nc = $rc.WriteErrorsUncorrected }
  $solBk = 'BACKUP JÁ (OneDrive/HD externo) e planejar troca do disco.'
  if ("$($pd.HealthStatus)" -ne 'Healthy') { Add-Achado 'Disco' 2 "$($pd.FriendlyName): saúde=$($pd.HealthStatus)" $solBk }
  if ($rc.Wear -ge 90) { Add-Achado 'Disco' 2 "$($pd.FriendlyName): desgaste $($rc.Wear)%" $solBk } elseif ($rc.Wear -ge 70) { Add-Achado 'Disco' 1 "$($pd.FriendlyName): desgaste $($rc.Wear)%" 'Planejar troca; manter backup.' }
  if ($rc.ReadErrorsUncorrected -gt 0 -or $rc.WriteErrorsUncorrected -gt 0) { Add-Achado 'Disco' 2 "$($pd.FriendlyName): erros não corrigidos" $solBk }
  if ($rc.Temperature -ge 70) { Add-Achado 'Disco' 1 "$($pd.FriendlyName): $($rc.Temperature) °C" 'SSD quente: melhorar ventilação; dissipador M.2 se couber.' }
}
if (Get-Command smartctl -ErrorAction SilentlyContinue) {
  foreach ($dv in (& smartctl --scan -j | ConvertFrom-Json).devices) {
    $j = & smartctl -a -j $dv.name | ConvertFrom-Json
    if ($j.nvme_smart_health_information_log) {
      $n = $j.nvme_smart_health_information_log
      $discos += [ordered]@{ nome = "$($j.model_name) (smartctl)"; nvme_usado_pct = $n.percentage_used; nvme_spare = $n.available_spare; media_errors = $n.media_errors; desligamentos_inseguros = $n.unsafe_shutdowns }
      if ($n.critical_warning -ne 0 -or $n.media_errors -gt 0) { Add-Achado 'Disco' 2 "$($j.model_name): NVMe critical_warning/media_errors > 0" 'BACKUP JÁ; trocar SSD.' }
    }
    foreach ($a in $j.ata_smart_attributes.table) { if ($a.id -in 5, 187, 188, 197, 198 -and $a.raw.value -gt 0) { Add-Achado 'Disco' 2 "$($j.model_name): SMART $($a.id) $($a.name)=$($a.raw.value)" 'Preditor forte de falha (Backblaze): BACKUP e trocar disco.' } }
    if ($j.smart_status.passed -eq $false) { Add-Achado 'Disco' 2 "$($j.model_name): SMART FAILED" 'BACKUP JÁ; trocar disco.' }
  }
}
$R.discos = $discos
$evDisk = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $desde; Id = 7, 11, 51, 129, 153, 157 } | Where-Object { $_.ProviderName -match 'disk|stornvme|storahci|iaStor' })
$evNtfs = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Ntfs'; Id = 55, 98; StartTime = $desde })
$vols = @(Get-Volume | Where-Object { $_.DriveLetter -and $_.Size -gt 0 } | ForEach-Object { [pscustomobject]@{ letra = "$($_.DriveLetter):"; tam_gb = [math]::Round($_.Size / 1GB, 0); livre_gb = [math]::Round($_.SizeRemaining / 1GB, 1); livre_pct = [math]::Round(100 * $_.SizeRemaining / $_.Size, 0) } })
$R.discos_eventos = [ordered]@{ io_erros = $evDisk.Count; ntfs_corrupcao = $evNtfs.Count }
$R.volumes = $vols
if ($evDisk.Count -ge 5) { Add-Achado 'Disco' 2 "$($evDisk.Count) erros de E/S no disco" 'Backup; rodar chkdsk /scan e diagnóstico do fabricante.' } elseif ($evDisk.Count -ge 1) { Add-Achado 'Disco' 1 "$($evDisk.Count) erro(s) de E/S no disco" 'Acompanhar; atualizar firmware/driver de armazenamento.' }
if ($evNtfs.Count) { Add-Achado 'Disco' 1 "$($evNtfs.Count) aviso(s) de corrupção NTFS" 'Rodar: chkdsk C: /scan' }
$solEsp = 'Configurações → Sistema → Armazenamento → Recomendações de limpeza; ativar Sensor de Armazenamento; mover jogos/vídeos p/ outro disco; OneDrive "Liberar espaço".'
foreach ($v in $vols) {
  if ($v.livre_pct -lt 10) { Add-Achado 'Disco' $(if ($v.livre_pct -lt 5) { 2 } else { 1 }) "Volume $($v.letra) só $($v.livre_pct)% livre ($($v.livre_gb) GB)" $solEsp }
}

# ======================= 10. Hardware geral =======================
Step 'erros de hardware'
$whea = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $desde })
$wheaFatal = @($whea | Where-Object { $_.Id -in 1, 18, 20, 46 -or $_.Level -le 2 }).Count
$bsod = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $desde }).Count
$tdr  = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 4101; StartTime = $desde }).Count
$mem  = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-MemoryDiagnostics-Results' } -MaxEvents 1
$R.hardware = [ordered]@{ whea_total = $whea.Count; whea_fatal = $wheaFatal; bsod = $bsod; gpu_tdr_4101 = $tdr; minidumps = @(Get-ChildItem C:\Windows\Minidump -File).Count; memdiag_ultimo = $(if ($mem) { "$($mem.Id) $($mem.TimeCreated)" } else { $null }) }
if ($wheaFatal -ge 1)       { Add-Achado 'Placa/CPU/RAM' 2 "$wheaFatal erro(s) de hardware fatais (WHEA)" 'Rodar ePSA (F12) e Diagnóstico de Memória do Windows; se persistir → assistência.' }
elseif ($whea.Count -ge 10) { Add-Achado 'Placa/CPU/RAM' 1 "$($whea.Count) erros de hardware corrigidos (WHEA)" 'Atualizar BIOS/chipset; acompanhar.' }
if ($bsod -ge 2) { Add-Achado 'Estabilidade' 2 "$bsod telas azuis em $Dias d" 'Ver minidumps (WhoCrashed/BlueScreenView); atualizar drivers; testar RAM.' } elseif ($bsod -eq 1) { Add-Achado 'Estabilidade' 1 '1 tela azul' 'Acompanhar; atualizar drivers.' }
if ($tdr -ge 3) { Add-Achado 'GPU' 1 "$tdr travamentos do driver de vídeo" 'Atualizar driver da GPU (instalação limpa); checar temperatura.' }
if ($mem -and $mem.Id -eq 1202) { Add-Achado 'RAM' 2 'Teste de memória do Windows encontrou erros' 'Trocar/reencaixar pente de RAM.' }

# ======================= 11. Estabilidade e lentidão =======================
$rel  = Get-CimInstance Win32_ReliabilityStabilityMetrics | Sort-Object TimeGenerated -Descending | Select-Object -First 1
$boot = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 10
$bootMs = @($boot | ForEach-Object { [int](([xml]$_.ToXml()).Event.EventData.Data | Where-Object Name -eq 'BootTime').'#text' })
$R.estabilidade = [ordered]@{ indice_confiabilidade = $(if ($rel) { [math]::Round($rel.SystemStabilityIndex, 1) }); boot_s_ultimos = @($bootMs | ForEach-Object { [math]::Round($_ / 1000, 0) }) }
if ($rel -and $rel.SystemStabilityIndex -lt 5) { Add-Achado 'Estabilidade' 1 "Índice de confiabilidade $([math]::Round($rel.SystemStabilityIndex,1))/10" 'Abrir "Exibir histórico de confiabilidade" e ver o app que mais falha.' }
if ($bootMs.Count -ge 3) { $bMed = ($bootMs | Measure-Object -Average).Average / 1000; if ($bMed -gt 120) { Add-Achado 'Lentidão' 1 "Boot médio $([math]::Round($bMed)) s" 'Reduzir programas de inicialização; liberar espaço no C:.' } }
$R.dell = [ordered]@{ supportassist = [bool](Get-Service | Where-Object Name -match 'SupportAssist'); command_monitor = [bool](Get-CimInstance -Namespace root/dcim/sysman -ClassName DCIM_Chassis) }

# ======================= 12. Wi-Fi / rede =======================
Step 'Wi-Fi e rede'
function Get-WlanField($txt, $keys) { foreach ($k in $keys) { $m = [regex]::Match($txt, "(?im)^\s*$k\s*:\s*(.+)$"); if ($m.Success) { return $m.Groups[1].Value.Trim() } } }
$wl = (netsh wlan show interfaces) -join "`n"
$wifi = [ordered]@{}
$wifi.estado  = Get-WlanField $wl @('State', 'Estado')
$wifi.ssid    = Get-WlanField $wl @('SSID')
$wifi.radio   = Get-WlanField $wl @('Radio type', 'Tipo de r\S{1,3}dio')
$wifi.banda   = Get-WlanField $wl @('Band', 'Banda')
$wifi.canal   = Get-WlanField $wl @('Channel', 'Canal')
$sig          = Get-WlanField $wl @('Signal', 'Sinal')
$wifi.sinal_pct = if ($sig -match '(\d+)') { [int]$matches[1] } else { $null }
$rx = Get-WlanField $wl @('Receive rate \(Mbps\)', 'Taxa de recep\S{2,5}o \(Mbps\)'); $tx = Get-WlanField $wl @('Transmit rate \(Mbps\)', 'Taxa de transmiss\S{1,3}o \(Mbps\)')
$wifi.rx_mbps = if ($rx -match '([\d.,]+)') { [double]($matches[1] -replace ',', '.') } else { $null }
$wifi.tx_mbps = if ($tx -match '([\d.,]+)') { [double]($matches[1] -replace ',', '.') } else { $null }
$wifi.conectado = [bool]($wifi.ssid)
$wad = Get-NetAdapter -Physical | Where-Object { $_.PhysicalMediaType -match '802\.11|Wireless' -or $_.InterfaceDescription -match 'Wi-?Fi|Wireless|WLAN|802\.11' } | Select-Object -First 1
if ($wad) {
  $wifi.adaptador = $wad.InterfaceDescription; $wifi.driver_versao = $wad.DriverVersion
  $wifi.driver_data = $(if ($wad.DriverDate) { ([datetime]$wad.DriverDate).ToString('yyyy-MM-dd') })
  $pm = Get-NetAdapterPowerManagement -Name $wad.Name
  $wifi.economia_energia_adaptador = "$($pm.AllowComputerToTurnOffDevice)"
  $wifi.props = @(Get-NetAdapterAdvancedProperty -Name $wad.Name | Where-Object { $_.DisplayName -match 'Roaming|Preferred Band|Banda preferida|MIMO|Power|Energia|Throughput|Wireless Mode|Modo sem fio|Channel Width|Largura' } | ForEach-Object { [pscustomobject]@{ prop = $_.DisplayName; valor = $_.DisplayValue } })
  $wifi.suporta_5ghz = [bool]((@(netsh wlan show drivers) -join ' ') -match '802\.11a|802\.11ac|802\.11ax|5 ?GHz')
}
$vpn = @(Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -match 'VPN|TAP-|WireGuard|Tunnel|Hamachi|ZeroTier|Tailscale|Fortinet|AnyConnect|Radmin' } | Select-Object -ExpandProperty InterfaceDescription)
$wifi.vpn_ativa = $vpn
$gw = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object RouteMetric | Select-Object -First 1).NextHop
$wifi.gateway = $gw
$wifi.dns = @(Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object { $_.ServerAddresses -and $_.InterfaceAlias -notmatch 'Loopback' } | Select-Object -ExpandProperty ServerAddresses -Unique)
function Ping-Stats($alvo, $n) {
  $p = New-Object System.Net.NetworkInformation.Ping; $ok = @(); $perdas = 0
  for ($i = 0; $i -lt $n; $i++) { try { $r = $p.Send($alvo, 1000); if ($r.Status -eq 'Success') { $ok += [int]$r.RoundtripTime } else { $perdas++ } } catch { $perdas++ }; Start-Sleep -Milliseconds 150 }
  if (-not $ok.Count) { return [pscustomobject]@{ alvo = $alvo; media_ms = $null; jitter_ms = $null; perda_pct = 100 } }
  $avg = ($ok | Measure-Object -Average).Average
  $jit = 0; if ($ok.Count -gt 1) { $jit = (@(1..($ok.Count - 1) | ForEach-Object { [math]::Abs($ok[$_] - $ok[$_ - 1]) }) | Measure-Object -Average).Average }
  [pscustomobject]@{ alvo = $alvo; media_ms = [math]::Round($avg, 0); jitter_ms = [math]::Round($jit, 0); perda_pct = [math]::Round(100 * $perdas / $n, 0) }
}
if ($gw) {
  $n = if ($Rapido) { 8 } else { 20 }
  $wifi.ping_roteador = Ping-Stats $gw $n
  $wifi.ping_internet = Ping-Stats '1.1.1.1' $n
  $dnsMs = @('google.com', 'microsoft.com', 'wikipedia.org', 'github.com') | ForEach-Object { $d = $_; (Measure-Command { Resolve-DnsName $d -DnsOnly -NoHostsFile -QuickTimeout | Out-Null }).TotalMilliseconds }
  $wifi.dns_ms = [math]::Round(($dnsMs | Measure-Object -Average).Average, 0)
}
# tráfego de fundo (3 s) e processos com mais conexões
$nif1 = @(Get-CimInstance Win32_PerfRawData_Tcpip_NetworkInterface); Start-Sleep 3; $nif2 = @(Get-CimInstance Win32_PerfRawData_Tcpip_NetworkInterface)
$bytes = 0; foreach ($a in $nif2) { $b0 = $nif1 | Where-Object Name -eq $a.Name | Select-Object -First 1; if ($b0) { $bytes += ([double]$a.BytesTotalPersec - [double]$b0.BytesTotalPersec) } }
$wifi.trafego_fundo_kbps = [math]::Round($bytes * 8 / 3 / 1000, 0)
$conn = Get-NetTCPConnection -State Established | Where-Object { $_.RemoteAddress -notmatch '^(127\.|::1|0\.0\.0\.0)' } | ForEach-Object { (Get-Process -Id $_.OwningProcess).ProcessName } | Group-Object | Sort-Object Count -Descending | Select-Object -First 6
$wifi.conexoes_por_processo = @($conn | ForEach-Object { [pscustomobject]@{ processo = $_.Name; conexoes = $_.Count } })
$R.wifi = $wifi
if ($wifi.conectado) {
  $s = $wifi.sinal_pct
  if ($s -ne $null -and $s -lt 40)     { Add-Achado 'Wi-Fi' 2 "Sinal fraco: $s%" 'Aproximar do roteador, tirar obstáculos (paredes, micro-ondas), usar repetidor/mesh ou cabo.' }
  elseif ($s -ne $null -and $s -lt 65) { Add-Achado 'Wi-Fi' 1 "Sinal médio: $s%" 'Aproximar do roteador ou reposicioná-lo (alto e central).' }
  $is24 = ($wifi.banda -match '2[.,]4') -or (-not $wifi.banda -and ($wifi.canal -as [int]) -in 1..14)
  if ($is24) {
    if ($wifi.suporta_5ghz) { Add-Achado 'Wi-Fi' 1 "Conectado em 2,4 GHz (canal $($wifi.canal))" 'Usar a rede 5 GHz do roteador (mais rápida, menos interferência). No adaptador: Banda preferida = 5 GHz.' }
    else { Add-Achado 'Wi-Fi' 0 "Conectado em 2,4 GHz (canal $($wifi.canal))" 'Usar canal 1, 6 ou 11 no roteador.' }
  }
  if ($wifi.radio -match '802\.11[bg]$|802\.11n$') { Add-Achado 'Wi-Fi' 1 "Padrão antigo: $($wifi.radio)" 'Roteador ou adaptador limitando: preferir 802.11ac/ax (Wi-Fi 5/6).' }
  if ($wifi.rx_mbps -and $wifi.rx_mbps -lt 100) { Add-Achado 'Wi-Fi' 0 "Velocidade de link $($wifi.rx_mbps) Mbps" 'Link baixo = sinal/banda ruins; ver itens acima.' }
}
if ($wifi.ping_roteador) {
  $pr = $wifi.ping_roteador; $pi = $wifi.ping_internet
  if ($pr.perda_pct -ge 5 -or $pr.media_ms -ge 30 -or $pr.jitter_ms -ge 20) { Add-Achado 'Wi-Fi' 1 "Conexão até o roteador instável: $($pr.media_ms) ms, jitter $($pr.jitter_ms) ms, perda $($pr.perda_pct)%" 'Problema local (Wi-Fi): interferência, distância ou driver. Testar perto do roteador ou com cabo.' }
  elseif ($pi -and ($pi.media_ms -ge 80 -or $pi.perda_pct -ge 3)) { Add-Achado 'Wi-Fi' 1 "Internet lenta além do roteador: $($pi.media_ms) ms, perda $($pi.perda_pct)%" 'Wi-Fi ok; gargalo no provedor/roteador. Reiniciar roteador; falar com a operadora.' }
  if ($wifi.dns_ms -ge 150) { Add-Achado 'Wi-Fi' 1 "DNS lento: $($wifi.dns_ms) ms" 'Trocar DNS para 1.1.1.1 / 8.8.8.8 (Configurações → Rede → Wi-Fi → Propriedades de hardware → Atribuição de servidor DNS).' }
}
if ($wad -and $wifi.driver_data -and [datetime]$wifi.driver_data -lt (Get-Date).AddYears(-2)) { Add-Achado 'Wi-Fi' 1 "Driver Wi-Fi de $($wifi.driver_data)" 'Baixar driver novo no site do fabricante (Service Tag) ou Intel/Killer/Realtek.' }
if ($wifi.economia_energia_adaptador -eq 'Enabled') { Add-Achado 'Wi-Fi' 0 'Economia de energia ligada no adaptador Wi-Fi' 'Gerenciador de Dispositivos → Wi-Fi → Gerenciamento de energia → desmarcar "Permitir que o computador desligue"; Plano de energia → Adaptador sem fio = Desempenho máximo.' }
if ($vpn.Count) { Add-Achado 'Wi-Fi' 0 "VPN/túnel ativo: $($vpn -join ', ')" 'VPN aumenta latência; desligar se não estiver usando.' }
if ($wifi.trafego_fundo_kbps -ge 2000) {
  Add-Achado 'Wi-Fi' 1 "Tráfego em segundo plano: $([math]::Round($wifi.trafego_fundo_kbps/1000,1)) Mbps" "Algo está baixando/enviando. Mais conexões: $(($wifi.conexoes_por_processo | Select-Object -First 3 | ForEach-Object { $_.processo }) -join ', '). Pausar OneDrive/Steam/Windows Update; limitar Otimização de Entrega."
}

# ======================= 12b. Programas rodando possivelmente inúteis =======================
Step 'programas em segundo plano'
$catalogo = [ordered]@{
  'Bloatware/antivírus extra' = '^(McAfee.*|mc-.*|mfe.*|McUICnt|McCSPServiceHost|ModuleCoreService|PEFService|MMSSHOST|WebAdvisor.*|Norton.*|avast.*|AvastUI|AVG.*|TikTok.*|WildTangent.*)$'
  'Launcher de jogo'          = '^(steam|steamwebhelper|steamservice|EpicGamesLauncher|EpicWebHelper|Battle\.net|wgc|wgc_renderer|wgc_api|Overwolf.*|RiotClient.*|EADesktop|EABackgroundService|EALocalHostSvc|UbisoftConnect|upc|GalaxyClient.*|RockstarService|SocialClubHelper|Playnite.*)$'
  'Chat/música'               = '^(Discord|Spotify|SpotifyWebHelper|Telegram|WhatsApp|ms-teams|Teams|Slack|Zoom|Skype.*)$'
  'Assistente/atualizador'    = '^(browser_assistant|opera_autoupdate|GoogleUpdate|GoogleCrashHandler.*|MicrosoftEdgeUpdate|AdobeARM|AdobeCollabSync|CCXProcess|Creative Cloud.*|AdobeIPCBroker|CoreSync|jusched|DropboxUpdate|MathWorksServiceHost|3DEXPERIENCE.*|wallpaper32|wallpaper64|wallpaperservice32|webwallpaper32|PhoneExperienceHost|YourPhone|Widgets|WidgetService|Cortana|GameBar|GameBarFTServer|XboxPcAppFT|CrossDeviceResume)$'
}
$sugestoes = @{
  'Bloatware/antivírus extra' = 'Desinstalar (Configurações → Apps).'
  'Launcher de jogo'          = 'Fechar quando não estiver jogando e desativar "abrir com o Windows" (o jogo abre o launcher sozinho).'
  'Chat/música'               = 'Desativar "abrir com o Windows" no próprio app; abrir só quando usar.'
  'Assistente/atualizador'    = 'Desativar na inicialização; o app se atualiza quando você abrir.'
  'Segundo plano pesado'      = 'Verificar se você usa; se não, fechar e desativar na inicialização.'
}
$startTxt = (@($startup | ForEach-Object { "$($_.nome) $($_.comando)" }) -join ' | ')
$rodando = New-Object System.Collections.ArrayList
foreach ($g in (Get-Process | Group-Object ProcessName)) {
  $p0 = $g.Group | Select-Object -First 1
  $nome = $g.Name; $emp = "$($p0.Company)"
  $cat = $null
  foreach ($c in $catalogo.Keys) { if ($nome -match $catalogo[$c]) { $cat = $c; break } }
  if (-not $cat -and $emp -match 'McAfee|NortonLifeLock|Gen Digital|Avast|AVG|WildTangent|ByteDance') { $cat = 'Bloatware/antivírus extra' }
  $ram = [math]::Round((($g.Group | Measure-Object WorkingSet64 -Sum).Sum) / 1MB, 0)
  if (-not $cat -and $ram -ge 300 -and -not ($g.Group | Where-Object { $_.MainWindowHandle -ne 0 }) -and $emp -and $emp -notmatch 'Microsoft|Intel|NVIDIA|AMD|Realtek|Dell|Killer|Rivet|Qualcomm' -and $nome -notmatch '^(svchost|System|Registry|Memory Compression|dwm|csrss|lsass|services|wininit|MsMpEng|claude|node|python|pwsh|powershell)$') { $cat = 'Segundo plano pesado' }
  if ($cat) {
    [void]$rodando.Add([pscustomobject]@{ nome = $nome; descricao = "$($p0.Description)"; empresa = $emp; categoria = $cat; ram_mb = $ram; instancias = $g.Count
      na_inicializacao = [bool]($startTxt -match ('(^|[\\/" ])' + [regex]::Escape($nome) + '(\.exe)?\b')); sugestao = $sugestoes[$cat] })
  }
}
$rodando = @($rodando | Sort-Object ram_mb -Descending)
$ramRec = ($rodando | Measure-Object ram_mb -Sum).Sum
$R.programas_rodando = [ordered]@{ itens = $rodando; ram_recuperavel_mb = $ramRec }
if ($rodando.Count) {
  $sevP = if ($ramUso -ge 80 -and $ramRec -ge 1000) { 1 } else { 0 }
  Add-Achado 'Programas' $sevP "$($rodando.Count) programa(s) possivelmente dispensável(is) rodando agora (~$([math]::Round($ramRec/1024,1)) GB de RAM): $(($rodando | Select-Object -First 4 | ForEach-Object nome) -join ', ')" 'Ver aba "Programas": fechar o que não está usando e desativar na inicialização (Gerenciador de Tarefas → Aplicativos de inicialização).'
}

# ======================= 13. Riscos futuros, score e priorização =======================
function Get-Risco($a) {
  $m = "$($a.msg)"
  switch -Regex ($a.area) {
    '^Bateria$'         { if ($m -match 'não detectada') { return 'Desliga na hora se a fonte soltar; perda de trabalho.' } return 'Autonomia segue caindo; bateria velha pode estufar (empurra touchpad/teclado) e, estufada, vira risco de incêndio.' }
    '^Energia$'         { if ($m -match 'tomada') { return 'Mau contato no conector de carga esquenta/faísca e pode queimar o circuito de carga da placa.' } return 'Cada queda pode corromper arquivos/SSD; se a causa for placa/VRM, tende a evoluir para o PC não ligar.' }
    '^Térmica/Energia$' { return 'CPU travada em baixo desempenho; com fonte errada, carga lenta e bateria sobrecarregada.' }
    '^Térmica$'         { if ($m -match 'repouso') { return 'Se já esquenta parado, em uso pesado vai bater no limite: desligamentos, throttling e desgaste acelerado da placa (capacitores/VRM), bateria e solda.' } if ($m -match 'não medida') { return 'Superaquecimento passa despercebido até virar desligamento ou dano.' } return 'Throttling (menos FPS/desempenho) e calor que acelera o desgaste da bateria, da solda da CPU/GPU e dos capacitores/VRM da placa.' }
    '^Ventoinha$'       { return 'Superaquecimento rápido, desligamentos e dano permanente à CPU/GPU/placa.' }
    '^RAM$'             { if ($m -match 'Teste de memória') { return 'Telas azuis e arquivos corrompidos.' } return 'Travamentos, apps fechando sozinhos e uso pesado do arquivo de paginação (deixa tudo lento e gasta o SSD).' }
    '^Processos$'       { return 'CPU ocupada sem parar: mais calor, ruído, bateria drenando e lentidão.' }
    '^Programas$'       { return 'RAM e CPU que faltam para jogos/trabalho; mais calor e menos bateria.' }
    '^Inicialização$'   { return 'Boot cada vez mais lento e RAM ocupada desde o início; piora a cada app instalado.' }
    '^Bloatware$'       { return 'Pop-ups, lentidão e conflito com o Defender; PUPs podem coletar dados ou instalar mais lixo.' }
    '^Segurança$'       { if ($m -match 'ao mesmo tempo') { return 'Conflitos entre antivírus, lentidão e bloqueios falsos.' } if ($m -match 'desatualiz|Definições') { return 'Ameaças novas não detectadas.' } return 'Exposição a malware/ransomware: perda ou sequestro dos seus arquivos.' }
    '^Atualizações$'    { return 'Brechas de segurança abertas e bugs/drivers sem correção.' }
    '^Drivers$'         { return 'Travamentos, telas azuis e Wi-Fi/áudio/GPU instáveis.' }
    '^Disco$'           {
      if ($m -match 'livre') { return 'Windows Update falha, apps travam, o SSD perde velocidade e desgasta mais rápido; ao lotar 100% há risco de corromper arquivos.' }
      if ($m -match '°C') { return 'SSD reduz velocidade (throttling) e desgasta mais rápido.' }
      if ($m -match 'NTFS') { return 'Arquivos corrompidos e risco de o Windows não iniciar.' }
      return 'Perda total de dados a qualquer momento; falhas de disco costumam acelerar depois do primeiro sinal.' }
    '^Placa/CPU/RAM$'   { return 'Erros de hardware costumam anteceder falha: telas azuis frequentes e, no limite, placa/CPU que não liga.' }
    '^Estabilidade$'    { return 'Perda de trabalho não salvo; pode ser o primeiro sinal de hardware falhando.' }
    '^GPU$'             { return 'Tela preta e travamentos em jogos; se for calor, degrada a GPU.' }
    '^Lentidão$'        { return 'Piora conforme o disco enche e mais apps entram na inicialização.' }
    '^BIOS$'            { return 'Bugs de carga, térmica e estabilidade que já têm correção continuam no seu PC.' }
    '^Sistema$'         { return 'Lentidão progressiva e updates de segurança que não se aplicam até reiniciar.' }
    '^Wi-Fi$'           {
      if ($m -match 'roteador inst') { return 'Lag e desconexões frequentes em jogos e chamadas.' }
      if ($m -match 'além do roteador') { return 'Lentidão contínua; vale cobrar a operadora.' }
      if ($m -match 'DNS') { return 'Sites demoram para começar a carregar.' }
      if ($m -match 'Driver') { return 'Quedas e incompatibilidades após updates do Windows.' }
      if ($m -match 'segundo plano') { return 'Banda consumida sem você ver: lag e downloads lentos.' }
      if ($m -match 'VPN') { return 'Latência maior e velocidade menor enquanto ligada.' }
      if ($m -match 'Economia') { return 'Quedas de conexão ao economizar energia ou acordar da suspensão.' }
      return 'Quedas, lag em jogos/chamadas e downloads lentos.' }
    default { return '' }
  }
}
foreach ($a in $achados) { $a | Add-Member -NotePropertyName risco -NotePropertyValue (Get-Risco $a) -Force }
$pen = ($achados | ForEach-Object { @(0, 7, 20)[$_.sev] } | Measure-Object -Sum).Sum
$score = [math]::Max(0, 100 - [int]$pen)
$R.score = $score
$R.classe = if ($score -ge 85) { 'Saudável' } elseif ($score -ge 60) { 'Atenção' } else { 'Risco' }
$R.achados = @($achados | Sort-Object @{ Expression = { $_.sev }; Descending = $true }, area)

# ======================= 14. Saídas =======================
Step 'gerando relatório'
$base = Join-Path $Saida "pcdoc_$ts"
$histFile = Join-Path $Saida 'historico.csv'
$cLivre = ($vols | Where-Object letra -eq 'C:' | Select-Object -First 1).livre_pct
$novo = [pscustomobject]@{ data = $ts; score = $score; bat_saude = $R.bateria.saude_pct; kp41 = $k41; throttle37 = $thr; whea = $whea.Count; bsod = $bsod; io_err = $evDisk.Count; cpu_temp = $cpuT; gpu_temp = $gpuT; ram_pct = $ramUso; c_livre_pct = $cLivre; wifi_sinal = $wifi.sinal_pct; ping_gw_ms = $wifi.ping_roteador.media_ms }
$old = @(if (Test-Path $histFile) { Import-Csv $histFile })
$cols = @(@($novo.PSObject.Properties.Name) + @($old | ForEach-Object { $_.PSObject.Properties.Name }) | Select-Object -Unique)
@($old) + @($novo) | Select-Object $cols | Export-Csv $histFile -NoTypeInformation -Encoding utf8
$R.historico = @(Import-Csv $histFile)

$json = $R | ConvertTo-Json -Depth 7
$json | Out-File "$base.json" -Encoding utf8

$md = @("# PCdoc — $($cs.Manufacturer) $($cs.Model) — $ts", '', "**Score: $score/100 ($($R.classe))** · admin=$isAdmin · janela $Dias d", '', '| Área | Sev | Achado | Risco se não resolver | Solução |', '|---|---|---|---|---|')
foreach ($a in $R.achados) { $md += "| $($a.area) | $(@('ℹ️','⚠️','🔴')[$a.sev]) | $($a.msg) | $($a.risco) | $($a.solucao) |" }
if (-not $achados.Count) { $md += '| — | ✅ | Nada relevante | — | — |' }
$md | Out-File "$base.md" -Encoding utf8
} else {
  $json = Get-Content $RenderJson -Raw -Encoding UTF8
  if ($PSBoundParameters.ContainsKey('Idioma')) { $json = $json -replace '"idioma":\s*"[^"]*"', ('"idioma": "' + $Idioma + '"') }
  $base = Join-Path (Split-Path $RenderJson -Parent) (([IO.Path]::GetFileNameWithoutExtension($RenderJson)) + "_$Idioma")
}

$html = @'
<!DOCTYPE html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>PCdoc · check-up do PC</title>
<style>
:root{--bg:#f6f7f9;--card:#fff;--tx:#1d2330;--mut:#667085;--bd:#e4e7ec;--ok:#12a150;--warn:#c27c00;--crit:#d92d20;--info:#2e6fd9;--acc:#3b5bdb}
@media (prefers-color-scheme:dark){:root{--bg:#0f1218;--card:#171b23;--tx:#e6e8ec;--mut:#98a2b3;--bd:#2a303c;--acc:#7c93ff;--ok:#32c26e;--warn:#e8a317;--crit:#f04438;--info:#5b8def}}
*{box-sizing:border-box}body{margin:0;font:15px/1.45 system-ui,"Segoe UI",Roboto,sans-serif;background:var(--bg);color:var(--tx)}
.wrap{max-width:1100px;margin:0 auto;padding:24px}
header{display:flex;gap:24px;align-items:center;flex-wrap:wrap}
.gauge{position:relative;width:150px;height:150px}.gauge svg{transform:rotate(-90deg)}
.gauge .n{position:absolute;inset:0;display:flex;flex-direction:column;align-items:center;justify-content:center}
.gauge .n b{font-size:42px;line-height:1}.gauge .n span{color:var(--mut);font-size:13px}
h1{margin:0 0 4px;font-size:22px}.sub{color:var(--mut);font-size:14px}
.pill{display:inline-block;padding:2px 10px;border-radius:99px;font-weight:600;font-size:13px;color:#fff}
.cards{display:grid;grid-template-columns:repeat(auto-fill,minmax(170px,1fr));gap:12px;margin:22px 0}
.card{background:var(--card);border:1px solid var(--bd);border-radius:12px;padding:14px}
.card .k{color:var(--mut);font-size:12px;text-transform:uppercase;letter-spacing:.04em}.card .v{font-size:22px;font-weight:650;margin-top:4px}
.card .d{font-size:12px;color:var(--mut)}
.tabs{display:flex;gap:6px;flex-wrap:wrap;margin:8px 0 14px}
.tabs button{border:1px solid var(--bd);background:var(--card);color:var(--tx);padding:6px 12px;border-radius:99px;cursor:pointer;font:inherit;font-size:13px}
.tabs button.on{background:var(--acc);border-color:var(--acc);color:#fff}
.issue{background:var(--card);border:1px solid var(--bd);border-left:5px solid var(--mut);border-radius:10px;margin-bottom:8px}
.issue summary{list-style:none;cursor:pointer;padding:12px 14px;display:flex;gap:10px;align-items:center;flex-wrap:wrap}
.issue summary::-webkit-details-marker{display:none}
.issue .area{color:var(--mut);font-size:12px;min-width:110px}.issue .sol{padding:0 14px 14px 14px;border-top:1px dashed var(--bd);padding-top:10px;margin:0 14px}
.issue .sol b{color:var(--acc)}
.s2{border-left-color:var(--crit)}.s1{border-left-color:var(--warn)}.s0{border-left-color:var(--info)}
.tag{font-size:11px;font-weight:700;padding:2px 8px;border-radius:6px;color:#fff;white-space:nowrap}
.t2{background:var(--crit)}.t1{background:var(--warn)}.t0{background:var(--info)}
section{margin-top:28px}h2{font-size:17px;margin:0 0 10px}
table{width:100%;border-collapse:collapse;background:var(--card);border:1px solid var(--bd);border-radius:10px;overflow:hidden;font-size:13px}
td,th{padding:7px 10px;border-bottom:1px solid var(--bd);text-align:left;vertical-align:top}th{color:var(--mut);font-weight:600}
.grid2{display:grid;grid-template-columns:repeat(auto-fit,minmax(320px,1fr));gap:14px}
.spark{background:var(--card);border:1px solid var(--bd);border-radius:12px;padding:14px}
.muted{color:var(--mut)}
.nav{display:flex;gap:4px;flex-wrap:wrap;border-bottom:1px solid var(--bd);margin:8px 0 4px}
.nav button{border:0;background:none;color:var(--mut);padding:10px 14px;cursor:pointer;font:inherit;font-weight:600;border-bottom:3px solid transparent}
.nav button.on{color:var(--acc);border-bottom-color:var(--acc)}
.issue .risk{margin:0 14px;padding:10px 0 6px;border-top:1px dashed var(--bd);color:var(--tx)}.issue .risk b{color:var(--warn)}
.issue .risk+.sol{border-top:0;padding-top:4px}
footer{margin:30px 0 10px;color:var(--mut);font-size:12px}
</style></head><body><div class="wrap" id="app"></div>
<script id="data" type="application/json">__DATA__</script>
<script>
const D=JSON.parse(document.getElementById('data').textContent);
const LANG=String(D.idioma||navigator.language||'pt').slice(0,2).toLowerCase();
const I18N={en:{"Saudável": "Healthy", "Risco": "At risk", "Atualizações": "Updates", "Bloatware": "Bloatware", "Drivers": "Drivers", "Energia": "Power", "Lentidão": "Slowness", "Placa/CPU/RAM": "Board/CPU/RAM", "Segurança": "Security", "Sistema": "System", "Térmica": "Thermal", "Térmica/Energia": "Thermal/Power", "Ventoinha": "Fan", "RAM": "RAM", "GPU": "GPU", "BIOS": "BIOS", "Wi-Fi": "Wi-Fi", "sensor da placa (aprox.)": "board sensor (approx.)", "Fonte de temperatura": "Temperature source", "Mede": "Measures", "Confiabilidade": "Reliability", "alta": "high", "média": "medium", "nenhuma": "none","Abre c/ Windows": "Starts w/ Windows", "Abre com o Windows": "Starts with Windows", "Adaptador": "Adapter", "Atenção": "Warning", "Atual": "Current", "Atualização": "Update", "Banda / canal": "Band / channel", "Bateria %": "Battery %", "Bateria": "Battery", "C: livre %": "C: free %", "CPU %": "CPU %", "CPU °C": "CPU °C", "Categoria": "Category", "Crítico": "Critical", "Código": "Code", "DESLIGADO": "OFF", "Data": "Date", "Desgaste": "Wear", "Disco C:": "Drive C:", "Disco": "Disk", "Dispositivo com erro": "Device with error", "Economia de energia": "Power saving", "Estabilidade": "Stability", "Hardware e segurança": "Hardware & security", "Horas": "Hours", "Idade (anos)": "Age (years)", "Instalado dispensável": "Unneeded installed app", "Instâncias": "Instances", "Internet ": "Internet ", "Item": "Item", "Média": "Average", "Mais CPU agora": "Top CPU now", "Mais RAM": "Top RAM", "Máx": "Max", "O que fazer": "What to do", "Onde": "Where", "Padrão": "Standard", "Pendentes": "Pending", "Perda": "Loss", "Perda/mês": "Loss/month", "Ping roteador ms": "Router ping ms", "Ping roteador": "Router ping", "Prioridades e riscos": "Priorities & risks", "Prioridades, riscos e soluções": "Priorities, risks & fixes", "Processos": "Processes", "Programa": "Program", "Programas dispensáveis": "Unneeded programs", "Programas": "Programs", "Proteção": "Protection", "Rede": "Network", "Reinício pendente": "Restart pending", "Rode o PCdoc de novo em outro dia para ver a evolução aqui.": "Run the check-up again on another day to see the trend here.", "Roteador ": "Router ", "Saúde": "Health", "Segurança, atualizações e drivers": "Security, updates & drivers", "Sinal": "Signal", "Suporta 5 GHz": "5 GHz support", "Tendência": "Trend", "Teste": "Test", "Valor": "Value", "Wi-Fi e rede": "Wi-Fi & network", "inativo": "inactive", "ativo": "active", "nenhum encontrado": "none found", "nenhum": "none", "não verificado": "not checked", "não": "no", "sim": "yes", "Info": "Info", " · desatualizado": " · outdated", "% livre": "% free", "Último update": "Last update", "Link RX/TX": "Link RX/TX", "Capacidade": "Capacity", "Ciclos": "Cycles", "Desligamentos súbitos": "Sudden shutdowns", "CPU limitada pelo firmware": "CPU limited by firmware", "Erros WHEA": "WHEA errors", "Telas azuis": "Blue screens", "DNS (resolução)": "DNS (lookup)", "Tráfego em 2º plano": "Background traffic", "Conexões: ": "Connections: ", "VPN ativa": "VPN active", "Driver": "Driver", "Firewall ": "Firewall ", "Heurística: launchers, apps de chat/música, atualizadores, bloatware e processos pesados em segundo plano sem janela. Feche só o que você não usa.": "Heuristic: launchers, chat/music apps, updaters, bloatware and heavy windowless background processes. Close only what you do not use.", "PCdoc v2.1 · só leitura · rode mensalmente para acompanhar a tendência. Crítico de disco: faça backup antes de qualquer coisa.": "PCdoc v2.1 · read-only · run monthly to track trends. Critical disk finding: back up before anything else.", "⏳ Risco se não resolver: ": "⏳ Risk if not fixed: ", "🛠 Como resolver: ": "🛠 How to fix: ", "✅ Nada aqui.": "✅ Nothing here.", "✅ Nenhum programa dispensável rodando.": "✅ No unneeded programs running.", "Hardware": "Hardware", "sem sensor (LHM)": "no sensor (LHM)", "crítico(s)": "critical", "atenção": "warning", "de 100": "of 100", "autonomia": "runtime", "pico": "peak", "ligado há": "up", "coletado": "collected", "sem admin": "not admin", "desgaste": "wear", "tela azul": "blue screen", "deslig. súbito": "sudden shutdown", "Todos": "All", "Críticos": "Critical", "Rodando agora e possivelmente inúteis": "Running now and possibly unneeded", "de RAM recuperável": "RAM recoverable", "Inicialização": "Startup", "instalados dispensáveis": "unneeded installed", "execuções": "runs"},es:{"Saudável": "Saludable", "Risco": "En riesgo", "Atualizações": "Actualizaciones", "Bloatware": "Bloatware", "Drivers": "Drivers", "Energia": "Energía", "Lentidão": "Lentitud", "Placa/CPU/RAM": "Placa/CPU/RAM", "Segurança": "Seguridad", "Sistema": "Sistema", "Térmica": "Térmica", "Térmica/Energia": "Térmica/Energía", "Ventoinha": "Ventilador", "Inicialização": "Inicio", "sensor da placa (aprox.)": "sensor de placa (aprox.)", "Fonte de temperatura": "Fuente de temperatura", "Mede": "Mide", "Confiabilidade": "Confiabilidad", "alta": "alta", "média": "media", "nenhuma": "ninguna","Abre c/ Windows": "Inicia c/ Windows", "Abre com o Windows": "Inicia con Windows", "Adaptador": "Adaptador", "Atenção": "Atención", "Atual": "Actual", "Atualização": "Actualización", "Banda / canal": "Banda / canal", "Bateria %": "Batería %", "Bateria": "Batería", "C: livre %": "C: libre %", "Categoria": "Categoría", "Crítico": "Crítico", "Código": "Código", "DESLIGADO": "APAGADO", "Data": "Fecha", "Desgaste": "Desgaste", "Disco C:": "Disco C:", "Disco": "Disco", "Dispositivo com erro": "Dispositivo con error", "Economia de energia": "Ahorro de energía", "Estabilidade": "Estabilidad", "Hardware e segurança": "Hardware y seguridad", "Horas": "Horas", "Idade (anos)": "Edad (años)", "Instalado dispensável": "Instalado innecesario", "Instâncias": "Instancias", "Média": "Media", "Mais CPU agora": "Más CPU ahora", "Mais RAM": "Más RAM", "Máx": "Máx", "O que fazer": "Qué hacer", "Onde": "Dónde", "Padrão": "Estándar", "Pendentes": "Pendientes", "Perda": "Pérdida", "Perda/mês": "Pérdida/mes", "Ping roteador ms": "Ping router ms", "Ping roteador": "Ping router", "Prioridades e riscos": "Prioridades y riesgos", "Prioridades, riscos e soluções": "Prioridades, riesgos y soluciones", "Processos": "Procesos", "Programa": "Programa", "Programas dispensáveis": "Programas innecesarios", "Programas": "Programas", "Proteção": "Protección", "Rede": "Red", "Reinício pendente": "Reinicio pendiente", "Rode o PCdoc de novo em outro dia para ver a evolução aqui.": "Ejecuta el chequeo otro día para ver la evolución aquí.", "Roteador ": "Router ", "Saúde": "Salud", "Segurança, atualizações e drivers": "Seguridad, actualizaciones y drivers", "Sinal": "Señal", "Suporta 5 GHz": "Soporta 5 GHz", "Tendência": "Tendencia", "Teste": "Prueba", "Valor": "Valor", "Wi-Fi e rede": "Wi-Fi y red", "inativo": "inactivo", "ativo": "activo", "nenhum encontrado": "ninguno", "nenhum": "ninguno", "não verificado": "no verificado", "não": "no", "sim": "sí", " · desatualizado": " · desactualizado", "% livre": "% libre", "Último update": "Última actualización", "Capacidade": "Capacidad", "Ciclos": "Ciclos", "Desligamentos súbitos": "Apagados repentinos", "CPU limitada pelo firmware": "CPU limitada por firmware", "Erros WHEA": "Errores WHEA", "Telas azuis": "Pantallas azules", "DNS (resolução)": "DNS (resolución)", "Tráfego em 2º plano": "Tráfico en 2º plano", "Conexões: ": "Conexiones: ", "VPN ativa": "VPN activa", "Heurística: launchers, apps de chat/música, atualizadores, bloatware e processos pesados em segundo plano sem janela. Feche só o que você não usa.": "Heurística: launchers, apps de chat/música, actualizadores, bloatware y procesos pesados sin ventana. Cierra solo lo que no uses.", "PCdoc v2.1 · só leitura · rode mensalmente para acompanhar a tendência. Crítico de disco: faça backup antes de qualquer coisa.": "PCdoc v2.1 · solo lectura · ejecútalo mensualmente. Disco crítico: haz copia de seguridad primero.", "⏳ Risco se não resolver: ": "⏳ Riesgo si no se resuelve: ", "🛠 Como resolver: ": "🛠 Cómo resolver: ", "✅ Nada aqui.": "✅ Nada aquí.", "✅ Nenhum programa dispensável rodando.": "✅ Ningún programa innecesario en ejecución.", "sem sensor (LHM)": "sin sensor (LHM)", "crítico(s)": "crítico(s)", "atenção": "atención", "de 100": "de 100", "autonomia": "autonomía", "pico": "pico", "ligado há": "encendido hace", "coletado": "recolectado", "sem admin": "sin admin", "desgaste": "desgaste", "tela azul": "pantalla azul", "deslig. súbito": "apagado súbito", "Todos": "Todos", "Críticos": "Críticos", "Rodando agora e possivelmente inúteis": "En ejecución y posiblemente innecesarios", "de RAM recuperável": "de RAM recuperable", "Inicialização": "Inicio", "instalados dispensáveis": "instalados innecesarios", "execuções": "ejecuciones"}};
const t=s=>(I18N[LANG]&&I18N[LANG][s])||s;
document.documentElement.lang=LANG;
const arr=x=>x==null?[]:Array.isArray(x)?x:[x];
const $=(t,a={},...c)=>{const e=document.createElement(t);for(const k in a){if(k==='html')e.innerHTML=a[k];else if(k.startsWith('on'))e.addEventListener(k.slice(2),a[k]);else e.setAttribute(k,a[k])}c.flat().forEach(x=>{if(x!=null)e.append(x)});return e};
const col=s=>s>=85?'var(--ok)':s>=60?'var(--warn)':'var(--crit)';
const sevName=[t('Info'),t('Atenção'),t('Crítico')];
const A=arr(D.achados).map(a=>({...a,sev:+a.sev}));
const app=document.getElementById('app');
const r=60,C=2*Math.PI*r,sc=D.score;
const S=D.sistema||{};
const n2=A.filter(a=>a.sev==2).length,n1=A.filter(a=>a.sev==1).length,n0=A.filter(a=>a.sev==0).length;
app.append($('header',{},
  $('div',{class:'gauge',html:`<svg width="150" height="150"><circle cx="75" cy="75" r="${r}" fill="none" stroke="var(--bd)" stroke-width="14"/><circle cx="75" cy="75" r="${r}" fill="none" stroke="${col(sc)}" stroke-width="14" stroke-linecap="round" stroke-dasharray="${C}" stroke-dashoffset="${C*(1-sc/100)}"/></svg><div class="n"><b>${sc}</b><span>${t('de 100')}</span></div>`}),
  $('div',{},
    $('h1',{},`${S.fabricante||''} ${S.modelo||''}`),
    $('div',{class:'sub'},`${S.cpu||''} · ${S.ram_gb} GB RAM · ${S.so||''}`),
    $('div',{class:'sub'},`Service Tag ${S.servicetag||'—'} · BIOS ${S.bios||''} (${S.bios_data||''}) · ${t('ligado há')} ${Math.round((S.uptime_h||0)/24*10)/10} d · ${t('coletado')} ${String(D.coletado_em).replace('T',' ')}${D.admin?'':' · ⚠️ '+t('sem admin')}`),
    $('div',{style:'margin-top:10px'},$('span',{class:'pill',style:`background:${col(sc)}`},t(D.classe)),
      $('span',{class:'muted'},`  ${n2} ${t('crítico(s)')} · ${n1} ${t('atenção')} · ${n0} info`)))));
const B=typeof D.bateria==='object'&&D.bateria?D.bateria:{},W=D.wifi||{},T=D.termica||{},M=D.memoria||{};
const Cv=arr(D.volumes).find(v=>v.letra==='C:')||{};
const disk=arr(D.discos)[0]||{};
const PR=D.programas_rodando||{};
const card=(k,v,d,c)=>$('div',{class:'card'},$('div',{class:'k'},t(k)),$('div',{class:'v',style:c?`color:${c}`:''},v==null?'—':String(v)),$('div',{class:'d'},d||''));
const lvl=(x,w,c,inv)=>x==null?null:(inv?(x<=c?'var(--crit)':x<=w?'var(--warn)':'var(--ok)'):(x>=c?'var(--crit)':x>=w?'var(--warn)':'var(--ok)'));
const pr=W.ping_roteador||{},pi=W.ping_internet||{};
app.append($('div',{class:'cards'},
  card('Bateria',B.saude_pct!=null?B.saude_pct+'%':null,B.autonomia_atual?`${t('autonomia')} ${String(B.autonomia_atual).replace('PT','').toLowerCase()}`:'',lvl(B.saude_pct,80,60,true)),
  card('CPU',T.cpu_c!=null?T.cpu_c+' °C':(T.cpu_aprox_c!=null?'~'+T.cpu_aprox_c+' °C':null),T.cpu_c!=null?(T.cpu_max_sessao_c!=null?`${t('pico')} ${T.cpu_max_sessao_c} °C`:''):(T.cpu_aprox_c!=null?t('sensor da placa (aprox.)'):t('sem sensor (LHM)')),lvl(T.cpu_c,85,95)),
  card('GPU',T.gpu_c!=null?T.gpu_c+' °C':null,T.gpu_hotspot_c?`hotspot ${T.gpu_hotspot_c} °C`:'',lvl(T.gpu_c,87,95)),
  card('RAM',M.uso_pct!=null?M.uso_pct+'%':null,`commit ${M.commit_gb}/${M.commit_limite_gb} GB`,lvl(M.uso_pct,80,90)),
  card('Disco C:',Cv.livre_pct!=null?Cv.livre_pct+t('% livre'):null,`${Cv.livre_gb??'—'} de ${Cv.tam_gb??'—'} GB`,lvl(Cv.livre_pct,10,5,true)),
  card('SSD',disk.saude||null,`${t('desgaste')} ${disk.desgaste_pct??'—'}% · ${disk.temp_c??'—'} °C`,disk.saude&&disk.saude!=='Healthy'?'var(--crit)':'var(--ok)'),
  card('Programas dispensáveis',arr(PR.itens).length,`~${Math.round((PR.ram_recuperavel_mb||0)/102.4)/10} GB RAM`,arr(PR.itens).length>5?'var(--warn)':null),
  card('Wi-Fi',W.sinal_pct!=null?W.sinal_pct+'%':(W.conectado?null:'off'),W.ssid?`${W.banda||''} ${W.radio||''} · canal ${W.canal||'—'}`:'',lvl(W.sinal_pct,65,40,true)),
  card('Ping roteador',pr.media_ms!=null?pr.media_ms+' ms':null,`internet ${pi.media_ms??'—'} ms · DNS ${W.dns_ms??'—'} ms`,lvl(pr.media_ms,30,80)),
  card('Estabilidade',D.estabilidade?.indice_confiabilidade??null,`${D.hardware?.bsod??0} ${t('tela azul')} · ${D.energia?.kernel_power_41??0} ${t('deslig. súbito')}`,lvl(D.estabilidade?.indice_confiabilidade,5,3,true))
));
// navegação por abas
const TABS=[['prio',t('Prioridades e riscos')],['prog',t('Programas')],['rede',t('Wi-Fi e rede')],['hw',t('Hardware e segurança')],['tend',t('Tendência')]];
const nav=$('nav',{class:'nav'});const pages={};
TABS.forEach(([id,l])=>{pages[id]=$('div',{class:'page','data-tab':id});nav.append($('button',{'data-tab':id,onclick:()=>show(id)},l))});
function show(id){Object.entries(pages).forEach(([k,p])=>p.style.display=k===id?'':'none');[...nav.children].forEach(b=>b.classList.toggle('on',b.dataset.tab===id));try{history.replaceState(null,'','#'+id)}catch(e){}}
app.append(nav,...Object.values(pages));
const tbl=(head,rows)=>$('table',{},$('tr',{},...head.map(h=>$('th',{},h))),...rows.map(r=>$('tr',{},...r.map(c=>c instanceof Node?$('td',{},c):$('td',{},c==null||c===''?'—':String(c))))));
const sec=(h,...c)=>$('section',{},$('h2',{},t(h)),...c);
// Prioridades
const list=$('div');let filt='all';
const areas=[...new Set(A.map(a=>a.area))];
function render(){list.innerHTML='';const xs=A.filter(a=>filt==='all'||(filt[0]==='#'?a.sev==+filt.slice(1):a.area===filt));
  if(!xs.length)list.append($('div',{class:'card'},t('✅ Nada aqui.')));
  xs.forEach((a,i)=>{const d=$('details',{class:'issue s'+a.sev},
    $('summary',{},$('span',{class:'tag t'+a.sev},sevName[a.sev]),$('span',{class:'area'},t(a.area)),$('span',{},a.msg)),
    a.risco?$('div',{class:'risk'},$('b',{},t('⏳ Risco se não resolver: ')),a.risco):null,
    $('div',{class:'sol'},$('b',{},t('🛠 Como resolver: ')),a.solucao||'—'));if(a.sev>=1&&i<3)d.open=true;list.append(d)});}
const tabs=$('div',{class:'tabs'});
const mk=(k,l)=>{const b=$('button',{onclick:()=>{filt=k;[...tabs.children].forEach(x=>x.classList.remove('on'));b.classList.add('on');render()}},l);return b};
tabs.append(mk('all',`${t('Todos')} (${A.length})`),mk('#2',`🔴 ${t('Críticos')} (${n2})`),mk('#1',`⚠️ ${t('Atenção')} (${n1})`),mk('#0',`ℹ️ Info (${n0})`),...areas.map(a=>mk(a,t(a))));tabs.firstChild.classList.add('on');
pages.prio.append(sec('Prioridades, riscos e soluções',tabs,list));render();
// Programas
const P=D.processos||{},I=D.inicializacao||{},PG=D.programas||{};
const its=arr(PR.itens);
const cats=[...new Set(its.map(x=>x.categoria))];let pf='all';
const plist=$('div');
function prender(){plist.innerHTML='';const xs=its.filter(x=>pf==='all'||x.categoria===pf);
  plist.append(xs.length?tbl([t('Programa'),t('Categoria'),'RAM',t('Abre c/ Windows'),t('O que fazer')],xs.map(x=>[$('span',{},$('b',{},x.nome),$('div',{class:'muted',style:'font-size:12px'},[x.descricao,x.empresa].filter(Boolean).join(' · '))),x.categoria,x.ram_mb+' MB'+(x.instancias>1?` (${x.instancias}×)`:''),x.na_inicializacao?t('sim'):t('não'),x.sugestao])):$('div',{class:'card'},t('✅ Nenhum programa dispensável rodando.')));}
const ptabs=$('div',{class:'tabs'});
const pmk=(k,l)=>{const b=$('button',{onclick:()=>{pf=k;[...ptabs.children].forEach(x=>x.classList.remove('on'));b.classList.add('on');prender()}},l);return b};
ptabs.append(pmk('all',`${t('Todos')} (${its.length})`),...cats.map(c=>pmk(c,`${c} (${its.filter(x=>x.categoria===c).length})`)));ptabs.firstChild.classList.add('on');
pages.prog.append(
  sec(`${t('Rodando agora e possivelmente inúteis')} · ~${Math.round((PR.ram_recuperavel_mb||0)/102.4)/10} GB ${t('de RAM recuperável')}`,$('div',{class:'muted',style:'margin-bottom:8px'},t('Heurística: launchers, apps de chat/música, atualizadores, bloatware e processos pesados em segundo plano sem janela. Feche só o que você não usa.')),ptabs,plist),
  sec('Processos',$('div',{class:'grid2'},
    tbl([t('Mais CPU agora'),t('CPU %'),'RAM MB'],arr(P.top_cpu).map(p=>[p.nome,p.cpu_pct,p.ram_mb])),
    tbl([t('Mais RAM'),'RAM MB',t('Instâncias')],arr(P.top_ram).map(p=>[p.nome,p.ram_mb,p.instancias])))),
  sec(`${t('Inicialização')} (${I.ativos||0}) · ${t('instalados dispensáveis')} (${arr(PG.suspeitos).length})`,$('div',{class:'grid2'},
    tbl([t('Abre com o Windows'),t('Onde')],arr(I.itens).map(i=>[i.nome,i.local])),
    tbl([t('Instalado dispensável'),t('Categoria')],arr(PG.suspeitos).length?arr(PG.suspeitos).map(s=>[s.nome,s.categoria]):[[t('nenhum encontrado'),'']]))));prender();
// Rede
pages.rede.append(sec('Wi-Fi e rede',$('div',{class:'grid2'},
  tbl([t('Item'),t('Valor')],[[t('Rede'),W.ssid],[t('Banda / canal'),`${W.banda||'—'} / ${W.canal||'—'}`],[t('Padrão'),W.radio],[t('Sinal'),W.sinal_pct!=null?W.sinal_pct+'%':null],[t('Link RX/TX'),`${W.rx_mbps??'—'} / ${W.tx_mbps??'—'} Mbps`],[t('Adaptador'),W.adaptador],[t('Driver'),`${W.driver_versao||'—'} (${W.driver_data||'—'})`],[t('Suporta 5 GHz'),W.suporta_5ghz?t('sim'):t('não')],[t('Economia de energia'),W.economia_energia_adaptador],['DNS',arr(W.dns).join(', ')],[t('VPN ativa'),arr(W.vpn_ativa).join(', ')||t('não')]]),
  tbl([t('Teste'),t('Média'),'Jitter',t('Perda')],[pr,pi].filter(p=>p.alvo).map(p=>[p.alvo===W.gateway?t('Roteador ')+p.alvo:t('Internet ')+p.alvo,(p.media_ms??'—')+' ms',(p.jitter_ms??'—')+' ms',p.perda_pct+'%']).concat([[t('DNS (resolução)'),(W.dns_ms??'—')+' ms','',''],[t('Tráfego em 2º plano'),(W.trafego_fundo_kbps??'—')+' kbps','','']],arr(W.conexoes_por_processo).map(c=>[t('Conexões: ')+c.processo,c.conexoes,'','']))))));
// Hardware e segurança
const SEG=D.seguranca||{},UP=D.atualizacoes||{},DR=D.drivers||{};
pages.hw.append(
  sec('Hardware',$('div',{class:'grid2'},
    tbl([t('Disco'),t('Saúde'),t('Desgaste'),'Temp',t('Horas')],arr(D.discos).map(d=>[d.nome,d.saude,d.desgaste_pct!=null?d.desgaste_pct+'%':d.nvme_usado_pct!=null?d.nvme_usado_pct+'%':null,d.temp_c!=null?d.temp_c+' °C':null,d.horas])),
    tbl(['Sensor',t('Atual'),t('Máx')],arr(T.sensores).filter(s=>s.SensorType==='Fan'||/Package|Tctl|GPU Core|Hot Spot|Composite|Memory|DIMM/i.test(s.Name)).slice(0,14).map(s=>[s.Name,s.Value,s.Max])),
    tbl([t('Fonte de temperatura'),t('Mede'),'°C',t('Confiabilidade')],arr(T.fontes).length?arr(T.fontes).map(f=>[f.fonte,f.alvo,f.c,t(f.confiabilidade)]):[[t('nenhuma'),'','','']]),
    tbl([t('Bateria'),t('Valor')],[[t('Saúde'),B.saude_pct!=null?B.saude_pct+'%':null],[t('Capacidade'),B.atual_mWh?`${Math.round(B.atual_mWh/100)/10} / ${Math.round(B.design_mWh/100)/10} Wh`:null],[t('Perda/mês'),B.perda_pct_mes!=null?B.perda_pct_mes+'%':null],[t('Ciclos'),B.ciclos],[t('Desligamentos súbitos'),D.energia?.kernel_power_41],[t('CPU limitada pelo firmware'),D.energia?.cpu_limitada_firmware_37],[t('Erros WHEA'),D.hardware?.whea_total],[t('Telas azuis'),D.hardware?.bsod]]))),
  sec('Segurança, atualizações e drivers',$('div',{class:'grid2'},
    tbl([t('Proteção'),'Status'],arr(SEG.antivirus).map(a=>[a.nome,(a.ativo?t('ativo'):t('inativo'))+(a.atualizado?'':t(' · desatualizado'))]).concat(arr(SEG.firewall).map(f=>[t('Firewall ')+f.perfil,f.ativo?t('ativo'):t('DESLIGADO')]))),
    tbl([t('Atualização'),t('Valor')],[[t('Último update'),UP.ultimo_update],[t('Reinício pendente'),UP.reinicio_pendente?t('sim'):t('não')],[t('Pendentes'),UP.pendentes==null?t('não verificado'):arr(UP.pendentes).length]].concat(arr(UP.pendentes).slice(0,6).map(t=>['',t]))),
    tbl([t('Driver'),t('Data'),t('Idade (anos)')],arr(DR.principais).map(d=>[d.dispositivo,d.data,d.idade_anos])),
    tbl([t('Dispositivo com erro'),t('Código')],arr(DR.com_problema).length?arr(DR.com_problema).map(d=>[d.nome,d.codigo]):[[t('nenhum'),'']]))));
// Tendência
const H=arr(D.historico);
if(H.length>1){const sp=(k,lab)=>{const v=H.map(h=>parseFloat(String(h[k]).replace(',','.'))).filter(x=>!isNaN(x));if(v.length<2)return null;const w=300,h=60,mn=Math.min(...v),mx=Math.max(...v),rg=(mx-mn)||1;
  const pts=v.map((y,i)=>`${(i/(v.length-1)*w).toFixed(1)},${(h-4-(y-mn)/rg*(h-8)).toFixed(1)}`).join(' ');
  return $('div',{class:'spark'},$('div',{class:'muted'},`${lab}: ${v[0]} → ${v[v.length-1]}`),$('div',{html:`<svg viewBox="0 0 ${w} ${h}" width="100%" height="${h}" preserveAspectRatio="none"><polyline points="${pts}" fill="none" stroke="var(--acc)" stroke-width="2" vector-effect="non-scaling-stroke"/></svg>`}))};
  pages.tend.append(sec(`${t('Tendência')} (${H.length} ${t('execuções')})`,$('div',{class:'grid2'},sp('score','Score'),sp('bat_saude',t('Bateria %')),sp('cpu_temp',t('CPU °C')),sp('ram_pct','RAM %'),sp('c_livre_pct',t('C: livre %')),sp('ping_gw_ms',t('Ping roteador ms')))));}
else pages.tend.append(sec('Tendência',$('div',{class:'card muted'},t('Rode o PCdoc de novo em outro dia para ver a evolução aqui.'))));
app.append($('footer',{},t('PCdoc v2.1 · só leitura · rode mensalmente para acompanhar a tendência. Crítico de disco: faça backup antes de qualquer coisa.')));
const h0=(location.hash||'').slice(1);show(pages[h0]?h0:'prio');
</script></body></html>
'@
$safe = $json -replace '</', '<\/'
$html.Replace('__DATA__', $safe) | Out-File "$base.html" -Encoding utf8

if (-not $RenderJson) { Write-Host "`nScore $score/100 ($($R.classe))  —  $($achados.Count) achado(s)" -ForegroundColor $(if ($score -ge 85) { 'Green' } elseif ($score -ge 60) { 'Yellow' } else { 'Red' })
}
Write-Host "Painel: $base.html"
if (-not $isAdmin) { Write-Warning 'Rode como Administrador: SMART, temperatura e alguns logs exigem.' }
if (-not $NaoAbrir) { Start-Process "$base.html" }
