#Requires -Version 5.1
<#
.SYNOPSIS
  切片工坊 · 一键自动下载、校验、解压、环境体检与启动验收脚本（支持 GitHub Releases 分卷 + 镜像回退）
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\install.ps1 -Repo "你的账号/qiepian-studio-release"
.EXAMPLE
  # 从本地目录或局域网/镜像源测试安装
  powershell -ExecutionPolicy Bypass -File .\install.ps1 -BaseUrl "http://127.0.0.1:18999" -InstallDir "D:\切片工坊" -SkipLaunch
#>
param(
    [string]$Repo = "",
    [string]$Tag = "latest",
    [string]$BaseUrl = "",
    [string]$InstallDir = "",
    [string]$MirrorPrefix = "https://gh-proxy.com/",
    [switch]$NoMirror,
    [switch]$AutoInstallPrereqs,
    [switch]$SkipLaunch,
    [switch]$NoShortcut
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

function Write-Step([string]$msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Write-Ok([string]$msg)   { Write-Host "  [OK] $msg" -ForegroundColor Green }
function Write-Warn([string]$msg) { Write-Host "  [WARN] $msg" -ForegroundColor Yellow }
function Write-Fail([string]$msg) { Write-Host "  [FAIL] $msg" -ForegroundColor Red }

# 1. 系统与架构校验
Write-Step "1/6 检查 Windows 系统环境"
if (-not [Environment]::Is64BitOperatingSystem) {
    Write-Fail "仅支持 Windows 10/11 64 位系统，当前为 32 位系统。"
    exit 1
}
$osVer = [System.Environment]::OSVersion.Version
if ($osVer.Major -lt 10) {
    Write-Fail "仅支持 Windows 10 (1809+) 或 Windows 11，当前版本：$osVer"
    exit 1
}
Write-Ok "系统满足要求：Windows 64 位 ($osVer)"

# 自动挑选推荐安装盘（优先非系统盘中剩余空间 >= 20GB 的盘，其次 C:\切片工坊）
if (-not $InstallDir) {
    $picked = $null
    $drives = Get-PSDrive -PSProvider FileSystem | Where-Object {
        $_.Free -ge (20GB) -and $_.Name -match '^[D-Z]$'
    } | Sort-Object Free -Descending
    if ($drives -and $drives.Count -gt 0) {
        $picked = "$($drives[0].Name):\切片工坊"
    } else {
        $picked = "C:\切片工坊"
    }
    $InstallDir = $picked
}
$InstallDir = $InstallDir.TrimEnd('\', '/')
if ($InstallDir.Length -gt 100) {
    Write-Fail "安装路径超过 100 字符（$InstallDir），请改为浅层目录如 D:\切片工坊"
    exit 1
}
if ($InstallDir -match 'Program Files|OneDrive|BaiduNetdisk|Desktop') {
    Write-Warn "不建议安装在 Program Files / 桌面 / 网盘同步目录，当前路径：$InstallDir"
}

$driveLetter = $InstallDir.Substring(0, 1).ToUpper()
$driveInfo = Get-PSDrive -Name $driveLetter -ErrorAction SilentlyContinue
if (-not $driveInfo) {
    Write-Fail "目标盘符 ${driveLetter}: 不存在。"
    exit 1
}
$freeGB = [Math]::Round($driveInfo.Free / 1GB, 1)
if ($freeGB -lt 20) {
    Write-Fail "目标盘 ${driveLetter}: 剩余空间仅 ${freeGB} GB（需至少 20 GB）。请用 -InstallDir 指定其他磁盘。"
    exit 1
}
Write-Ok "目标目录：$InstallDir（${driveLetter}: 剩余 ${freeGB} GB）"

# 2. 解析下载源 URL 列表
Write-Step "2/6 解析发布清单 manifest.json"
$urlsToTry = @()
if ($BaseUrl) {
    $urlsToTry += $BaseUrl.TrimEnd('/')
} else {
    if (-not $Repo) {
        Write-Fail "请传入 -Repo '你的GitHub用户名/仓库名' 或 -BaseUrl '下载基址'。"
        exit 1
    }
    $rawBase = if ($Tag -eq "latest") {
        "https://github.com/$Repo/releases/latest/download"
    } else {
        "https://github.com/$Repo/releases/download/$Tag"
    }
    if (-not $NoMirror -and $MirrorPrefix) {
        $urlsToTry += ($MirrorPrefix.TrimEnd('/') + "/" + $rawBase)
    }
    $urlsToTry += $rawBase
}

function Download-FileWithRetry([string]$fileName, [string]$destPath, [string[]]$bases) {
    $curl = (Get-Command curl.exe -ErrorAction SilentlyContinue)
    foreach ($b in $bases) {
        $url = "$b/$fileName"
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            Write-Host "  下载 $fileName （源: $b，第 $attempt 次）..."
            try {
                if ($curl) {
                    # curl.exe 原生支持断点续传 (-C -) 与自动重定向 (-L)
                    & $curl.Source -fL --retry 2 --connect-timeout 20 -C - -o $destPath $url
                    if ($LASTEXITCODE -eq 0 -and (Test-Path $destPath)) { return $true }
                } else {
                    Invoke-WebRequest -Uri $url -OutFile $destPath -UseBasicParsing -TimeoutSec 600
                    if (Test-Path $destPath) { return $true }
                }
            } catch {
                Write-Warn "下载重试失败：$($_.Exception.Message)"
            }
            Start-Sleep -Seconds 2
        }
    }
    return $false
}

$stageDir = Join-Path $InstallDir "_download_tmp"
New-Item -ItemType Directory -Force -Path $stageDir | Out-Null

$manifestPath = Join-Path $stageDir "manifest.json"
if (-not (Download-FileWithRetry "manifest.json" $manifestPath $urlsToTry)) {
    Write-Fail "无法下载 manifest.json，请检查网络连接或仓库地址。"
    exit 1
}
$manifest = Get-Content -Raw -Encoding UTF8 $manifestPath | ConvertFrom-Json
Write-Ok "版本：$($manifest.release_id)（v$($manifest.version)），分卷数：$($manifest.parts.Count)，总压缩包：$([Math]::Round($manifest.archive_size / 1GB, 2)) GB"

# 3. 逐卷下载并校验 SHA256
Write-Step "3/6 下载分卷并逐卷校验 SHA256"
$partPaths = @()
foreach ($part in $manifest.parts) {
    $pFile = Join-Path $stageDir $part.name
    $needDl = $true
    if (Test-Path $pFile) {
        $h0 = (Get-FileHash -Algorithm SHA256 -Path $pFile).Hash.ToLower()
        if ($h0 -eq $part.sha256.ToLower()) {
            Write-Ok "已存在且校验通过，跳过下载：$($part.name)"
            $needDl = $false
        }
    }
    if ($needDl) {
        if (-not (Download-FileWithRetry $part.name $pFile $urlsToTry)) {
            Write-Fail "分卷下载失败：$($part.name)"
            exit 1
        }
        $h = (Get-FileHash -Algorithm SHA256 -Path $pFile).Hash.ToLower()
        if ($h -ne $part.sha256.ToLower()) {
            Write-Fail "分卷校验失败：$($part.name)（期望 $($part.sha256)，实际 $h）。请重新运行本脚本。"
            Remove-Item -Force -ErrorAction SilentlyContinue $pFile
            exit 1
        }
        Write-Ok "校验通过：$($part.name)"
    }
    $partPaths += $pFile
}

# 4. 合并分卷 + 全包 SHA256 校验 + Windows 原生解压
Write-Step "4/6 合并分卷并解压到 $InstallDir"
$zipFull = Join-Path $stageDir $manifest.archive_name
$outStream = [System.IO.File]::Open($zipFull, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write)
try {
    $buf = New-Object byte[] (8MB)
    foreach ($pp in $partPaths) {
        $inStream = [System.IO.File]::OpenRead($pp)
        try {
            while (($read = $inStream.Read($buf, 0, $buf.Length)) -gt 0) {
                $outStream.Write($buf, 0, $read)
            }
        } finally {
            $inStream.Close()
        }
    }
} finally {
    $outStream.Close()
}
$zipSha = (Get-FileHash -Algorithm SHA256 -Path $zipFull).Hash.ToLower()
if ($zipSha -ne $manifest.archive_sha256.ToLower()) {
    Write-Fail "合并后压缩包 SHA256 不一致（期望 $($manifest.archive_sha256)，实际 $zipSha）"
    exit 1
}
Write-Ok "完整压缩包 SHA256 校验通过"

# 解压到 $InstallDir（压缩包顶层含「切片工坊/」，故按需对齐到 $InstallDir\切片工坊.exe）
$extractParent = Split-Path -Parent $InstallDir
if (-not $extractParent) { $extractParent = $InstallDir }
$tarExe = Join-Path $env:SystemRoot "System32\tar.exe"
$extractTmp = Join-Path $stageDir "_extract"
New-Item -ItemType Directory -Force -Path $extractTmp | Out-Null
if (Test-Path $tarExe) {
    & $tarExe -xf $zipFull -C $extractTmp
    if ($LASTEXITCODE -ne 0) {
        Write-Warn "tar.exe 解压返回 $LASTEXITCODE，回退 Expand-Archive..."
        Expand-Archive -Path $zipFull -DestinationPath $extractTmp -Force
    }
} else {
    Expand-Archive -Path $zipFull -DestinationPath $extractTmp -Force
}

$innerRoot = Join-Path $extractTmp "切片工坊"
$srcDir = if (Test-Path (Join-Path $innerRoot "切片工坊.exe")) { $innerRoot } else { $extractTmp }
if (-not (Test-Path (Join-Path $srcDir "切片工坊.exe"))) {
    Write-Fail "解压后未找到 切片工坊.exe，请检查压缩包完整性。"
    exit 1
}

# 将解压目录就位到 $InstallDir（保留不冲突的目录结构）
Get-ChildItem -Force $srcDir | ForEach-Object {
    $dst = Join-Path $InstallDir $_.Name
    if (Test-Path $dst) { Remove-Item -Recurse -Force $dst }
    Move-Item -Force $_.FullName $dst
}
# 清理临时下载与解压目录，节省磁盘空间
Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $stageDir

$exePath = Join-Path $InstallDir "切片工坊.exe"
$exeSha = (Get-FileHash -Algorithm SHA256 -Path $exePath).Hash.ToLower()
if ($manifest.exe_sha256 -and ($exeSha -ne $manifest.exe_sha256.ToLower())) {
    Write-Fail "切片工坊.exe 校验异常！"
    exit 1
}
# 解除 Windows 下载锁定标记
try { Unblock-File -Path $exePath -ErrorAction SilentlyContinue } catch {}
Write-Ok "解压完成并校验通过：$exePath"

# 创建桌面快捷方式
if (-not $NoShortcut) {
    try {
        $desktop = [Environment]::GetFolderPath("Desktop")
        $lnkPath = Join-Path $desktop "切片工坊.lnk"
        $ws = New-Object -ComObject WScript.Shell
        $sc = $ws.CreateShortcut($lnkPath)
        $sc.TargetPath = $exePath
        $sc.WorkingDirectory = $InstallDir
        $sc.Description = "切片工坊"
        $sc.Save()
        Write-Ok "已创建桌面快捷方式：$lnkPath"
    } catch {
        Write-Warn "桌面快捷方式创建失败（不影响直接双击 $exePath 启动）：$($_.Exception.Message)"
    }
}

# 5. 运行库体检（VC++ 2015-2022 x64 + Edge WebView2 Runtime）
Write-Step "5/6 检查 Windows 必备运行库（确保全部功能完整可用）"
$sys32 = Join-Path $env:SystemRoot "System32"
$vcMissing = @("vcruntime140.dll", "vcruntime140_1.dll", "msvcp140.dll") | Where-Object {
    -not (Test-Path (Join-Path $sys32 $_))
}
if ($vcMissing.Count -eq 0) {
    Write-Ok "Microsoft Visual C++ 2015-2022 (x64) 运行库已就绪"
} else {
    Write-Warn "缺少 VC++ 运行库文件：$($vcMissing -join ', ')"
    if ($AutoInstallPrereqs) {
        Write-Host "  正在从微软官网下载并静默安装 VC_redist.x64.exe..."
        $vcInstaller = Join-Path $env:TEMP "VC_redist.x64.exe"
        Invoke-WebRequest -Uri "https://aka.ms/vs/17/release/vc_redist.x64.exe" -OutFile $vcInstaller -UseBasicParsing
        Start-Process -FilePath $vcInstaller -ArgumentList "/install", "/quiet", "/norestart" -Wait
        Remove-Item -Force -ErrorAction SilentlyContinue $vcInstaller
        Write-Ok "VC++ 运行库安装完成"
    } else {
        Write-Warn "请从微软官网安装：https://aka.ms/vs/17/release/vc_redist.x64.exe"
    }
}

$wv2Keys = @(
    "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}",
    "HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}",
    "HKCU:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}"
)
$wv2Ok = $false
foreach ($k in $wv2Keys) {
    if (Test-Path $k) {
        $pv = (Get-ItemProperty -Path $k -ErrorAction SilentlyContinue).pv
        if ($pv) { $wv2Ok = $true; Write-Ok "Edge WebView2 Runtime 已就绪 (v$pv)"; break }
    }
}
if (-not $wv2Ok) {
    Write-Warn "未检测到 Edge WebView2 Runtime，打开可能白屏。微软官方下载：https://go.microsoft.com/fwlink/p/?LinkId=2124703"
}

# 6. 启动并验收（健康检查 + 9项可移植体检）
if ($SkipLaunch) {
    Write-Step "6/6 已按 -SkipLaunch 跳过自动启动"
    Write-Ok "全部安装与校验完成！双击 $exePath 即可使用。"
    exit 0
}

Write-Step "6/6 启动切片工坊并执行全功能就绪体检"
Start-Process -FilePath $exePath -WorkingDirectory $InstallDir
$ready = $false
$port = 9934
for ($i = 0; $i -lt 30; $i++) {
    Start-Sleep -Seconds 2
    try {
        $r = Invoke-RestMethod -Uri "http://127.0.0.1:$port/api/health" -TimeoutSec 3
        if ($r) { $ready = $true; break }
    } catch {}
}
if ($ready) {
    Write-Ok "切片工坊本地服务已启动（http://127.0.0.1:$port）"
    try {
        $p = Invoke-RestMethod -Uri "http://127.0.0.1:$port/api/about/portability" -TimeoutSec 5
        Write-Ok "启动体检结果：ok=$($p.ok) summary=$($p.summary | ConvertTo-Json -Compress)"
    } catch {
        Write-Warn "未能读取体检接口（不影响正常使用）"
    }
} else {
    Write-Warn "已拉起切片工坊，若首次弹出 SmartScreen 提示请点「更多信息 → 仍要运行」后再稍候几秒。"
}

Write-Host "`n=============================================" -ForegroundColor Green
Write-Host " 安装完成！接下来请用户本人完成：" -ForegroundColor Green
Write-Host "  1. 输入激活码（如提示需激活，复制机器码联系客服）" -ForegroundColor Green
Write-Host "  2. 登录会员账号（支持年卡/一日体验卡兑换码或充值）" -ForegroundColor Green
Write-Host "  3. 如需凌晨 00:00 自动回流数据，在软件内扫码绑定抖音/视频号一次" -ForegroundColor Green
Write-Host "=============================================" -ForegroundColor Green
