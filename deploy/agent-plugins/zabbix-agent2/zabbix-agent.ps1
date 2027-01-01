# zabbix-agent.ps1 -- Windows 侧 Zabbix Agent 2 安装脚本（插件中心统一 ABI）
#
# 与 Linux 的 zabbix-agent.sh 同一套 ABI：
#   zabbix-agent.ps1 install <base_url> <version> <pkg_file>
#   zabbix-agent.ps1 remove
#   zabbix-agent.ps1 status
# 结束必须打印 OPSANY_RESULT=success|failed action=... plugin=... version=...
#
# 为什么用 MSI：Zabbix 官方 Windows 包只有 MSI。注意包名区分：
#   zabbix_agent-7.0.x-...msi   = 经典 agent（服务名 "Zabbix Agent"，不是我们要的）
#   zabbix_agent2-7.0.x-...msi  = agent2（服务名 "Zabbix Agent 2"，统一用这个）
# msiexec /qn 静默安装并自动注册服务（带空格）。
# 安装参数 SERVER/SERVERACTIVE/HOSTNAME 是占位值，真实配置由平台配置下发覆盖。
#
# 兼容 PowerShell 5.1（Server 2012/2016/2019 自带），不使用 -SkipCertificateCheck 等 PS7 语法。

param(
    [Parameter(Position = 0)][string]$Action = "status",
    [Parameter(Position = 1)][string]$BaseUrl = "",
    [Parameter(Position = 2)][string]$Version = "",
    [Parameter(Position = 3)][string]$PkgFile = ""
)

$ErrorActionPreference = "Stop"
$Plugin = "zabbix-agent"
$ServiceName = "Zabbix Agent 2"
$DefaultPkg = "zabbix_agent2-7.0.25-windows-amd64-openssl.msi"
$Port = 10050
$WorkDir = Join-Path $env:ProgramData "OpsAny\cache"

function Write-Result([string]$Status, [string]$Act, [string]$Message) {
    Write-Host $Message
    Write-Host ("OPSANY_RESULT={0} action={1} plugin={2} version={3}" -f $Status, $Act, $Plugin, $Version)
}

function Get-InstalledProduct {
    # 走注册表比 Win32_Product 快很多（后者会触发 MSI 一致性检查，几十秒起）
    $keys = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    foreach ($key in $keys) {
        $item = Get-ItemProperty $key -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like "Zabbix Agent 2*" } |
            Select-Object -First 1
        if ($item) { return $item }
    }
    return $null
}

function Resolve-Package {
    # 1) 本地已存在的文件（插件中心把包放在 <WorkDir> 或直接给绝对路径）
    if ($PkgFile -and $PkgFile -ne "-") {
        if (Test-Path $PkgFile) { return $PkgFile }
        $candidate = Join-Path $WorkDir $PkgFile
        if (Test-Path $candidate) { return $candidate }
    }
    # 2) 从控制端标准布局下载
    $name = if ($PkgFile -and $PkgFile -ne "-") { $PkgFile } else { $DefaultPkg }
    if (-not $BaseUrl) { throw "BaseUrl is required when package is not cached locally" }
    $url = "{0}/uploads/agent/{1}/{2}/{3}" -f $BaseUrl.TrimEnd('/'), $Plugin, $Version, $name
    New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
    $dest = Join-Path $WorkDir $name
    try {
        Write-Host "下载安装包: $url"
        # PS 5.1 没有 -SkipCertificateCheck，用回调关闭校验（等价 curl --insecure）
        [Net.ServicePointManager]::ServerCertificateValidationCallback = { $true }
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = "SilentlyContinue"
        Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $dest
        if ((Get-Item $dest).Length -gt 1MB) { return $dest }
    } catch {
        Write-Host ("下载失败: {0}" -f $_.Exception.Message)
    }
    throw "找不到安装包 $name（URL: $url）"
}

function Test-PortListening([int]$P) {
    $conn = Get-NetTCPConnection -LocalPort $P -State Listen -ErrorAction SilentlyContinue
    return ($null -ne $conn)
}

switch ($Action) {
    "install" {
        try {
            $msi = Resolve-Package
            Write-Host "静默安装: $msi"
            $hostname = $env:COMPUTERNAME
            $logFile = Join-Path $env:TEMP ("zabbix-agent-install-" + (Get-Date -Format "yyyyMMddHHmmss") + ".log")
            # SERVER/SERVERACTIVE/HOSTNAME 为占位，配置下发（apply_config）负责写入真实值
            $args = @("/i", "`"$msi`"", "/qn", "/norestart", "/l*v", "`"$logFile`"",
                      "SERVER=127.0.0.1", "SERVERACTIVE=127.0.0.1", "HOSTNAME=$hostname")
            $p = Start-Process -FilePath "msiexec.exe" -ArgumentList $args -Wait -PassThru
            if ($p.ExitCode -ne 0) {
                Write-Host ("msiexec exit code: {0} (log: {1})" -f $p.ExitCode, $logFile)
                throw "msiexec 安装失败，退出码 $($p.ExitCode)"
            }

            $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
            if (-not $svc) { throw "MSI 安装完成但服务 $ServiceName 不存在" }
            # 经典 agent（zabbix_agent-*.msi）卸载后进程可能残留并占着 10050，
            # 导致 agent2 服务启动失败（bind: Only one usage of each socket address）。
            Stop-Process -Name zabbix_agentd -Force -ErrorAction SilentlyContinue
            if ($svc.StartType -ne "Automatic") { Set-Service -Name $ServiceName -StartupType Automatic }
            if ($svc.Status -ne "Running") { Start-Service -Name $ServiceName }
            $svc.WaitForStatus("Running", "30")

            Start-Sleep -Seconds 2
            $listening = Test-PortListening $Port
            $prod = Get-InstalledProduct
            $installedVer = if ($prod) { $prod.DisplayVersion } else { $Version }
            if (-not $listening) {
                throw "服务已启动但端口 $Port 未监听"
            }
            Write-Result "success" "install" ("Zabbix Agent 2 安装成功: {0}, 服务 Running, 端口 {1} 监听" -f $installedVer, $Port)
        } catch {
            Write-Result "failed" "install" ("安装失败: {0}" -f $_.Exception.Message)
        }
    }
    "remove" {
        try {
            $prod = Get-InstalledProduct
            if (-not $prod) {
                Write-Result "success" "remove" "未检测到 Zabbix Agent 2 安装记录，视为卸载成功"
                break
            }
            Write-Host ("卸载: {0} (QuietUninstallString/ProductCode)" -f $prod.DisplayName)
            $p = Start-Process -FilePath "msiexec.exe" -ArgumentList @("/x", "`"$($prod.PSChildName)`"", "/qn", "/norestart") -Wait -PassThru
            if ($p.ExitCode -ne 0) { throw "msiexec /x 退出码 $($p.ExitCode)" }
            $left = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
            if ($left) { throw "卸载后服务仍存在" }
            # msiexec /x 不会杀正在运行的 agent 进程，残留进程会占住 10050
            Stop-Process -Name zabbix_agentd, zabbix_agent2 -Force -ErrorAction SilentlyContinue
            Write-Result "success" "remove" "Zabbix Agent 2 卸载成功"
        } catch {
            Write-Result "failed" "remove" ("卸载失败: {0}" -f $_.Exception.Message)
        }
    }
    "status" {
        $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
        $prod = Get-InstalledProduct
        $ver = if ($prod) { $prod.DisplayVersion } else { "not installed" }
        Write-Host ("service={0}" -f $(if ($svc) { $svc.Status.ToString().ToLower() } else { "missing" }))
        Write-Host ("version={0}" -f $ver)
        Write-Host ("port {0}: {1}" -f $Port, $(if (Test-PortListening $Port) { "listening" } else { "not listening" }))
    }
    default {
        Write-Host "Usage: zabbix-agent.ps1 {install <base_url> <version> <pkg_file>|remove|status}"
        exit 2
    }
}
