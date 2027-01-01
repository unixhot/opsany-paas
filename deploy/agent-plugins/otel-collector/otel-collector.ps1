# otel-collector.ps1 -- Windows 侧 OpenTelemetry Collector 安装脚本（插件中心统一 ABI v4）
#
# 与 Linux 的 otel-collector.sh 同一套 ABI：
#   otel-collector.ps1 install <base_url> <version> <pkg_file>
#   otel-collector.ps1 remove
#   otel-collector.ps1 status
#   otel-collector.ps1 probe
#   otel-collector.ps1 plan    <base_url> <version> <pkg_file>
# 结束必须打印这两行（管控平台按第 1 行判定成败）：
#   OPSANY_RESULT=success action=install plugin=otel-collector version=<ver> mode=binary arch=amd64 check=ok
#   OPSANY_DETAIL=mode=binary service=active receivers=otlp,hostmetrics endpoint=<endpoint>
#
# 与 Linux 版的差异（Windows 平台事实，不是偷懒）：
#   * 官方只发 .msi（或 zip），MSI 安装后是 Windows 服务，不是 systemd unit；
#   * hostmetrics 的 filesystem scraper 在 Windows 上挂载点语义不同，默认不开，
#     只采 cpu/memory/load/disk/network/paging/processes；
#   * 配置目录由 MSI 决定（默认 C:\Program Files\OpenTelemetry Collector），
#     安装后用 registry 里的 InstallLocation 校正，再覆盖 config.yaml。
#
# 兼容 PowerShell 5.1（Server 2012/2016/2019 自带），不使用 PS7 专有语法。

param(
    [Parameter(Position = 0)][string]$Action = "status",
    [Parameter(Position = 1)][string]$BaseUrl = "",
    [Parameter(Position = 2)][string]$Version = "",
    [Parameter(Position = 3)][string]$PkgFile = ""
)

$ErrorActionPreference = "Stop"
$Plugin = "otel-collector"
$DefaultPkg = "otelcol-contrib_0.165.0_windows_x64.msi"
$WorkDir = Join-Path $env:ProgramData "OpsAny\cache"
$StateDir = Join-Path $env:ProgramData "OpsAny\otelcol"
$StorageDir = Join-Path $StateDir "storage"
$LogDir = Join-Path $StateDir "logs"

$GrpcPort = if ($env:OTEL_AGENT_GRPC_PORT) { $env:OTEL_AGENT_GRPC_PORT } else { "4317" }
$HttpPort = if ($env:OTEL_AGENT_HTTP_PORT) { $env:OTEL_AGENT_HTTP_PORT } else { "4318" }
$HealthPort = if ($env:OTEL_AGENT_HEALTH_PORT) { $env:OTEL_AGENT_HEALTH_PORT } else { "13133" }
# 平台网关地址：默认与本机同机（1318/4318 端口），跨机部署时用环境变量覆盖
$Endpoint = if ($env:OTEL_AGENT_ENDPOINT) { $env:OTEL_AGENT_ENDPOINT } else { "http://127.0.0.1:$HttpPort" }
$HostMetrics = if ($env:OTEL_AGENT_HOST_METRICS) { $env:OTEL_AGENT_HOST_METRICS } else { "1" }

function Write-Result([string]$Status, [string]$Act, [string]$Message, [string]$Check = "ok") {
    $svcState = "unknown"
    $svc = Get-OtelService
    if ($svc) { $svcState = $svc.Status.ToString().ToLower() }
    if ($Status -eq "success") {
        Write-Host ("OPSANY_RESULT=success action={0} plugin={1} version={2} mode=binary arch=amd64 check={3}" -f $Act, $Plugin, $Version, $Check)
        Write-Host ("OPSANY_DETAIL=mode=binary service={0} receivers={1} endpoint={2}" -f $svcState, $(if ($HostMetrics -eq "1") { "otlp,hostmetrics" } else { "otlp" }), $Endpoint)
    } else {
        Write-Host ("OPSANY_RESULT=failed action={0} plugin={1} version={2} mode=binary check={3}" -f $Act, $Plugin, $Version, $Check)
    }
    Write-Host $Message
}

function Get-OtelService {
    # MSI 注册的服务名随版本变过（otelcol-contrib / OpenTelemetry Collector），按前缀找最稳
    $svc = Get-Service | Where-Object { $_.Name -like "*otelcol*" -or $_.DisplayName -like "*OpenTelemetry Collector*" } |
        Select-Object -First 1
    return $svc
}

function Get-InstallLocation {
    $keys = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    foreach ($key in $keys) {
        $item = Get-ItemProperty $key -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like "*OpenTelemetry Collector*" } |
            Select-Object -First 1
        if ($item) {
            if ($item.InstallLocation -and (Test-Path $item.InstallLocation)) { return $item.InstallLocation.TrimEnd('\') }
            if ($item.DisplayVersion) { return "C:\Program Files\OpenTelemetry Collector" }
        }
    }
    return "C:\Program Files\OpenTelemetry Collector"
}

function Resolve-Package {
    if ($PkgFile -and $PkgFile -ne "-") {
        if (Test-Path $PkgFile) { return $PkgFile }
        $candidate = Join-Path $WorkDir $PkgFile
        if (Test-Path $candidate) { return $candidate }
    }
    $name = if ($PkgFile -and $PkgFile -ne "-") { $PkgFile } else { $DefaultPkg }
    if (-not $BaseUrl) { throw "没有本地安装包，且未提供 base_url，无法下载 $name" }
    $url = "{0}/uploads/agent/{1}/{2}/{3}" -f $BaseUrl.TrimEnd('/'), $Plugin, $Version, $name
    New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
    $dest = Join-Path $WorkDir $name
    Write-Host "下载安装包: $url"
    [Net.ServicePointManager]::ServerCertificateValidationCallback = { $true }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = "SilentlyContinue"
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $dest
    return $dest
}

function Write-CollectorConfig([string]$InstallDir) {
    New-Item -ItemType Directory -Force -Path $StateDir, $StorageDir, $LogDir | Out-Null
    $rootPath = ($InstallDir -replace '\\', '/')

    $tlsBlock = ""
    if ($Endpoint -notlike "https://*") {
        $tlsBlock = "    tls:`n      insecure: true`n"
    }

    $hostmetrics = ""
    $metricsPipeline = ""
    if ($HostMetrics -eq "1") {
        $hostmetrics = @"
  hostmetrics:
    collection_interval: 30s
    root_path: $rootPath
    scrapers:
      cpu: {}
      memory: {}
      load: {}
      disk: {}
      network: {}
      paging: {}
      processes: {}
      system: {}
"@
        $metricsPipeline = @"
    metrics:
      receivers: [otlp, hostmetrics]
      processors: [memory_limiter, resource/agent, batch]
      exporters: [otlphttp/gateway]
"@
    }

    $config = @"
# managed-by: OpsAny $Plugin $Version
# 由 otel-collector.ps1 自动生成，手工修改会在下次安装时被覆盖。
# 平台网关：$Endpoint
extensions:
  health_check:
    endpoint: 0.0.0.0:$HealthPort
  file_storage:
    directory: $($StorageDir -replace '\\','/')
    create_directory: true

receivers:
  otlp:
    protocols:
      grpc:
        endpoint: 0.0.0.0:$GrpcPort
      http:
        endpoint: 0.0.0.0:$HttpPort
        cors:
          allowed_origins:
            - "*"
          allowed_headers:
            - "*"
$hostmetrics
processors:
  memory_limiter:
    check_interval: 1s
    limit_percentage: 75
    spike_limit_percentage: 20
  resource/agent:
    attributes:
      - key: host.name
        value: "$env:COMPUTERNAME"
        action: upsert
      - key: observe.agent
        value: otel-collector
        action: upsert
  batch:
    timeout: 5s
    send_batch_size: 8192

exporters:
  otlphttp/gateway:
    endpoint: $Endpoint
$tlsBlock    timeout: 10s
    retry_on_failure:
      enabled: true
      initial_interval: 5s
      max_interval: 30s
    sending_queue:
      enabled: true
      num_consumers: 4
      queue_size: 5000
      storage: file_storage

service:
  telemetry:
    logs:
      level: info
    metrics:
      level: none
  extensions:
    - file_storage
    - health_check
  pipelines:
    traces:
      receivers: [otlp]
      processors: [memory_limiter, resource/agent, batch]
      exporters: [otlphttp/gateway]
    logs:
      receivers: [otlp]
      processors: [memory_limiter, resource/agent, batch]
      exporters: [otlphttp/gateway]
$metricsPipeline
"@
    $cfgPath = Join-Path $InstallDir "config.yaml"
    # MSI 默认配置通常只读，先去掉只读位再覆盖
    if (Test-Path $cfgPath) { Set-ItemProperty -Path $cfgPath -Name IsReadOnly -Value $false }
    Set-Content -Path $cfgPath -Value $config -Encoding UTF8
    return $cfgPath
}

function Do-Install {
    $pkg = Resolve-Package
    Write-Host "安装 OpenTelemetry Collector: $pkg"
    # /qn 静默；1625/1603 分别是「被策略拦」与「文件占用」，报出来便于现场判断
    $msiArgs = @("/i", "`"$pkg`"", "/qn", "/norestart")
    $proc = Start-Process msiexec.exe -ArgumentList $msiArgs -Wait -PassThru
    if ($proc.ExitCode -ne 0 -and $proc.ExitCode -ne 3010) {
        throw ("msiexec 返回 {0}（1603 常见于缺管理员权限或文件被占用）" -f $proc.ExitCode)
    }

    $installDir = Get-InstallLocation
    if (-not (Test-Path $installDir)) {
        throw "找不到安装目录：$installDir"
    }
    $cfg = Write-CollectorConfig $installDir
    Write-Host "配置已写入：$cfg"

    $svc = Get-OtelService
    if (-not $svc) { throw "MSI 安装后未找到 OpenTelemetry Collector 服务" }
    Set-Service -Name $svc.Name -StartupType Automatic
    Restart-Service -Name $svc.Name -Force
    Start-Sleep -Seconds 3

    foreach ($port in @($GrpcPort, $HttpPort, $HealthPort)) {
        Get-NetFirewallRule -DisplayName ("opsany-otel-{0}" -f $port) -ErrorAction SilentlyContinue | Remove-NetFirewallRule
        New-NetFirewallRule -DisplayName ("opsany-otel-{0}" -f $port) -Direction Inbound `
            -LocalPort $port -Protocol TCP -Action Allow | Out-Null
    }

    $svc = Get-OtelService
    $listening = (Get-NetTCPConnection -LocalPort $HttpPort -State Listen -ErrorAction SilentlyContinue) -ne $null
    if ($svc.Status -ne "Running" -or -not $listening) {
        throw ("服务状态={0}，端口 {1} 监听={2}（看日志：{3}）" -f $svc.Status, $HttpPort, $listening, (Join-Path $LogDir "otelcol.log"))
    }
    Write-Result "success" "install" "otel-collector 已启动，OTLP http=:${HttpPort} grpc=:${GrpcPort} endpoint=$Endpoint"
}

function Do-Remove {
    $svc = Get-OtelService
    if ($svc) {
        if ($svc.Status -eq "Running") { Stop-Service -Name $svc.Name -Force }
        # 卸载走 MSI：服务随产品一起移除，避免留下孤儿服务
        $installDir = Get-InstallLocation
        $uninstaller = Get-ChildItem -Path $installDir -Filter "*.msi" -ErrorAction SilentlyContinue | Select-Object -First 1
        $keys = @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
                  "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*")
        $product = $null
        foreach ($key in $keys) {
            $product = Get-ItemProperty $key -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -like "*OpenTelemetry Collector*" } | Select-Object -First 1
            if ($product) { break }
        }
        if ($product -and $product.PSChildName) {
            Start-Process msiexec.exe -ArgumentList @("/x", $product.PSChildName, "/qn", "/norestart") -Wait
        } elseif ($uninstaller) {
            Start-Process msiexec.exe -ArgumentList @("/x", "`"$($uninstaller.FullName)`"", "/qn", "/norestart") -Wait
        }
    }
    # 配置与队列目录保留：重装后不丢排队中的数据；确实要清理由运维手工删
    Write-Result "success" "remove" "已卸载otel-collector（配置与队列保留在 $StateDir）"
}

function Do-Status {
    $svc = Get-OtelService
    if (-not $svc) {
        Write-Host "未安装"
    } else {
        $installDir = Get-InstallLocation
        $exe = Join-Path $installDir "otelcol-contrib.exe"
        $ver = ""
        if (Test-Path $exe) {
            try { $ver = (& $exe --version 2>&1 | Select-Object -First 1) } catch { $ver = "" }
        }
        Write-Host ("服务={0} 状态={1} 目录={2} {3}" -f $svc.Name, $svc.Status, $installDir, $ver)
    }
    Write-Result "success" "status" "status 只读输出"
}

switch ($Action.ToLower()) {
    "install" { Do-Install }
    "remove" { Do-Remove }
    "status" { Do-Status }
    "probe" {
        $dir = Get-InstallLocation
        $exe = Join-Path $dir "otelcol-contrib.exe"
        if (Test-Path $exe) { & $exe --version 2>&1 | Select-Object -First 1 }
        exit 0
    }
    "plan" {
        Write-Host ("plugin={0} version={1} pkg={2} arch=amd64 install_dir={3}" -f $Plugin, $Version, $PkgFile, (Get-InstallLocation))
        Write-Host ("ports grpc={0} http={1} health={2} endpoint={3}" -f $GrpcPort, $HttpPort, $HealthPort, $Endpoint)
        exit 0
    }
    default {
        Write-Host "用法: otel-collector.ps1 install|remove|status|probe|plan <base_url> <version> <pkg_file>"
        exit 2
    }
}
