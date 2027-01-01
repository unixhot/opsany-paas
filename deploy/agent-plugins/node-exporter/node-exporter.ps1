# node-exporter.ps1 -- Windows 侧监控采集插件安装脚本（插件中心统一 ABI）
#
# 与 Linux 的 node-exporter.sh 同一套 ABI：
#   node-exporter.ps1 install <base_url> <version> <pkg_file> [port]
#   node-exporter.ps1 remove
#   node-exporter.ps1 status
# 结束必须打印 OPSANY_RESULT=success|failed action=... plugin=... version=...
# 插件中心就是靠这行判定成败（不看退出码，避免 PowerShell 的 $LASTEXITCODE 语义差异）。
#
# 为什么用 windows_exporter：node-exporter 官方没有 Windows 版本，Prometheus 社区对
# Windows 的等价物是 windows_exporter（同一个 exporter 生态、同一套 /metrics 语义），
# 默认监听 9182。
#
# 兼容 PowerShell 5.1（Server 2012/2016/2019 自带），不使用 -SkipCertificateCheck 等 PS7 语法。

param(
    [Parameter(Position = 0)][string]$Action = "status",
    [Parameter(Position = 1)][string]$BaseUrl = "",
    [Parameter(Position = 2)][string]$Version = "",
    [Parameter(Position = 3)][string]$PkgFile = "",
    [Parameter(Position = 4)][string]$Port = "9182"
)

$ErrorActionPreference = "Stop"
$Plugin = "node-exporter"
$ServiceName = "windows_exporter"
$DefaultPkg = "windows_exporter-0.32.1-amd64.msi"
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
            Where-Object { $_.DisplayName -like "windows_exporter*" } |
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
    # 2) 从控制端下载：优先标准布局，取不到回退老的 prom-exporter 目录
    $name = if ($PkgFile -and $PkgFile -ne "-") { $PkgFile } else { $DefaultPkg }
    $urls = @()
    if ($BaseUrl) {
        if ($Version) { $urls += ("{0}/uploads/agent/{1}/{2}/{3}" -f $BaseUrl.TrimEnd('/'), $Plugin, $Version, $name) }
        $urls += ("{0}/uploads/agent/prom-exporter/windows/{1}" -f $BaseUrl.TrimEnd('/'), $name)
    }
    New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
    $dest = Join-Path $WorkDir $name
    foreach ($url in $urls) {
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
    }
    throw "找不到安装包 $name（已尝试: $($urls -join ', ')）"
}

function Do-Install {
    $installed = Get-InstalledProduct
    # 已装旧版本也要升级：插件中心选 0.32.1 时不能因为机器上有 0.30.x 就跳过
    $needInstall = -not $installed
    if ($installed -and $Version -and ($installed.DisplayVersion -ne $Version)) {
        Write-Host ("版本不一致，升级 {0} -> {1}" -f $installed.DisplayVersion, $Version)
        $needInstall = $true
    }
    if ($needInstall) {
        $pkg = Resolve-Package
        Write-Host "安装 windows_exporter: $pkg"
        # EXTRA_FLAGS 让服务监听指定端口；ADDLOCAL=FirewallException 顺手放行防火墙
        $flags = "--web.listen-address=:{0}" -f $Port
        # 注意不要用 $args：它是 PowerShell 自动变量，赋值会覆盖当前函数的参数表
        $msiArgs = @("/i", "`"$pkg`"", "/qn", "/norestart", "ADDLOCAL=FirewallException", "EXTRA_FLAGS=$flags")
        $proc = Start-Process msiexec.exe -ArgumentList $msiArgs -Wait -PassThru
        if ($proc.ExitCode -ne 0) {
            throw ("msiexec 返回 {0}（1603 常见于缺少管理员权限或已有版本占用文件）" -f $proc.ExitCode)
        }
    } else {
        Write-Host ("已安装: {0} {1}" -f $installed.DisplayName, $installed.DisplayVersion)
    }

    Set-Service -Name $ServiceName -StartupType Automatic -ErrorAction Stop
    if ((Get-Service -Name $ServiceName).Status -ne "Running") {
        Start-Service -Name $ServiceName
    }
    # MSI 的防火墙规则不一定覆盖自定义端口，这里兜底放行
    Get-NetFirewallRule -DisplayName "windows_exporter-*" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    New-NetFirewallRule -DisplayName ("windows_exporter-{0}" -f $Port) -Direction Inbound `
        -LocalPort $Port -Protocol TCP -Action Allow | Out-Null

    Start-Sleep -Seconds 2
    $svc = Get-Service -Name $ServiceName
    $listen = (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) -ne $null
    if ($svc.Status -eq "Running" -and $listen) {
        Write-Result "success" "install" ("windows_exporter 已启动，监听 {0}" -f $Port)
        exit 0
    }
    throw ("服务状态={0}，端口 {1} 监听={2}" -f $svc.Status, $Port, $listen)
}

function Do-Remove {
    $installed = Get-InstalledProduct
    if (-not $installed) {
        Write-Result "success" "remove" "未安装，无需卸载"
        exit 0
    }
    if ((Get-Service -Name $ServiceName -ErrorAction SilentlyContinue).Status -eq "Running") {
        Stop-Service -Name $ServiceName -Force -ErrorAction SilentlyContinue
    }
    $proc = Start-Process msiexec.exe -ArgumentList @("/x", "$($installed.PSChildName)", "/qn", "/norestart") -Wait -PassThru
    if ($proc.ExitCode -ne 0) { throw ("msiexec 卸载返回 {0}" -f $proc.ExitCode) }
    Get-NetFirewallRule -DisplayName "windows_exporter-*" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    Write-Result "success" "remove" "windows_exporter 已卸载"
    exit 0
}

function Do-Status {
    $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if (-not $svc) {
        Write-Result "failed" "status" "windows_exporter 未安装"
        exit 1
    }
    $installed = Get-InstalledProduct
    $ver = if ($installed) { $installed.DisplayVersion } else { "" }
    $listen = (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) -ne $null
    $msg = ("服务={0} 监听{1}={2} 版本={3}" -f $svc.Status, $Port, $listen, $ver)
    if ($svc.Status -eq "Running" -and $listen) {
        Write-Result "success" "status" $msg
        exit 0
    }
    Write-Result "failed" "status" $msg
    exit 1
}

try {
    switch ($Action.ToLower()) {
        "install" { Do-Install }
        "remove" { Do-Remove }
        "status" { Do-Status }
        default { throw "不支持的动作: $Action（支持 install / remove / status）" }
    }
} catch {
    Write-Result "failed" $Action ("{0} 失败: {1}" -f $Plugin, $_.Exception.Message)
    exit 1
}
