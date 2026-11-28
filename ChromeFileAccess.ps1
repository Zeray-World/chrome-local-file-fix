#Requires -Version 5.1
<#
    名称：Chrome 本地文件访问 一键修复
    作用：让 file:// 打开的 HTML 能读取同目录/本地的其它文件
          （js / json / 图片 / 模型 / iframe 等），修掉
          "blocked by CORS policy" / "Failed to fetch" / "Not allowed to load local resource"。

    它修两条完全不同的路：
      A. 桌面快捷方式 —— 从桌面图标启动 Chrome 时带参数
      B. 文件关联     —— 双击 html 时带参数（关键！双击不走快捷方式，这是上一版漏掉的）
          B 又分两级：当前用户（免管理员，推荐） / 所有用户（需管理员）

    不写死盘符、用户名、安装路径；改之前自动备份；可随时还原。

    用法：
      1. 双击同目录「一键修复-双击运行.bat」（推荐）
      2. powershell -NoProfile -ExecutionPolicy Bypass -File ChromeFileAccess.ps1 -Action All
         -Action: Menu | All | Shortcut | AssocUser | AssocMachine | Restore | Status
#>
[CmdletBinding()]
param(
    [ValidateSet('Menu', 'All', 'Shortcut', 'AssocUser', 'AssocMachine', 'Restore', 'Status')]
    [string]$Action = 'Menu',

    # 可选：手动指定 chrome.exe（自动找不到时再用）
    [string]$ChromePath = ''
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

$Flag      = '--allow-file-access-from-files'
$ProgId    = 'ChromeHTML'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
$BackupDir = Join-Path $ScriptDir '备份'
$LnkBackup = Join-Path $BackupDir '快捷方式'
$RegBackup = Join-Path $BackupDir '注册表'
$StateFile = Join-Path $BackupDir '状态记录.txt'

# ---------------------------------------------------------------- 输出小工具
function Write-Title([string]$Text) {
    Write-Host ''
    Write-Host ('=' * 60) -ForegroundColor DarkCyan
    Write-Host "  $Text" -ForegroundColor Cyan
    Write-Host ('=' * 60) -ForegroundColor DarkCyan
}
function Write-Ok([string]$Text)   { Write-Host "  [OK]  $Text" -ForegroundColor Green }
function Write-Note([string]$Text) { Write-Host "  [i]   $Text" -ForegroundColor Gray }
function Write-Warn([string]$Text) { Write-Host "  [!]   $Text" -ForegroundColor Yellow }
function Write-Fail([string]$Text) { Write-Host "  [X]   $Text" -ForegroundColor Red }

function Test-IsAdmin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $pr = New-Object Security.Principal.WindowsPrincipal($id)
        return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function New-BackupDirs {
    foreach ($d in @($LnkBackup, $RegBackup)) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }
}

# ---------------------------------------------------------------- 找桌面目录
function Get-DesktopDirs {
    $list = New-Object System.Collections.Generic.List[string]
    $candidates = @(
        [Environment]::GetFolderPath('Desktop'),
        (Join-Path $env:USERPROFILE 'Desktop'),
        $(if ($env:PUBLIC)   { Join-Path $env:PUBLIC   'Desktop' }),
        $(if ($env:OneDrive) { Join-Path $env:OneDrive 'Desktop' })
    )
    foreach ($c in $candidates) {
        if ([string]::IsNullOrWhiteSpace($c)) { continue }
        if (Test-Path -LiteralPath $c) {
            $full = (Resolve-Path -LiteralPath $c).Path
            if (-not $list.Contains($full)) { $list.Add($full) }
        }
    }
    return $list
}

# ---------------------------------------------------------------- 找 chrome.exe
function Find-ChromeExe {
    $cands = New-Object System.Collections.Generic.List[string]

    # 1) 注册表 App Paths（装在哪都能找到）
    foreach ($key in @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe')) {
        try {
            $v = (Get-ItemProperty -LiteralPath $key -ErrorAction Stop).'(default)'
            if (-not [string]::IsNullOrWhiteSpace($v)) { $cands.Add($v) }
        } catch { }
    }

    # 2) 常见安装目录（用环境变量拼，不写死盘符）
    foreach ($root in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA)) {
        if ([string]::IsNullOrWhiteSpace($root)) { continue }
        $cands.Add((Join-Path $root 'Google\Chrome\Application\chrome.exe'))
    }

    # 3) PATH
    try { $cands.Add((Get-Command chrome.exe -ErrorAction Stop).Source) } catch { }

    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) {
            return (Resolve-Path -LiteralPath $c).Path
        }
    }
    return $null
}

function Resolve-ChromeExe {
    param([string]$Given)

    if (-not [string]::IsNullOrWhiteSpace($Given)) {
        $p = $Given.Trim().Trim('"')
        if (Test-Path -LiteralPath $p -PathType Leaf) { return (Resolve-Path -LiteralPath $p).Path }
        Write-Fail "指定的路径不存在：$p"
    }
    $found = Find-ChromeExe
    if ($found) { return $found }

    Write-Warn '没有自动找到 chrome.exe，需要你手动指定。'
    Write-Note '可以直接把 chrome.exe 拖进这个窗口，路径会自动填进来。回车 = 放弃。'
    for ($i = 0; $i -lt 3; $i++) {
        $ans = Read-Host '  chrome.exe 完整路径'
        if ([string]::IsNullOrWhiteSpace($ans)) { return $null }
        $ans = $ans.Trim().Trim('"')
        if (Test-Path -LiteralPath $ans -PathType Leaf) { return (Resolve-Path -LiteralPath $ans).Path }
        Write-Fail "路径不对：$ans"
    }
    Write-Fail '连续 3 次没给对路径，退出。'
    return $null
}

# ---------------------------------------------------------------- 快捷方式部分
function Get-ChromeShortcuts {
    $wsh = New-Object -ComObject WScript.Shell
    $result = @()
    foreach ($d in Get-DesktopDirs) {
        Get-ChildItem -LiteralPath $d -Filter '*.lnk' -File -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                $sc = $wsh.CreateShortcut($_.FullName)
                $t  = $sc.TargetPath
                if ($t -and (Split-Path -Leaf $t) -ieq 'chrome.exe' -and (Test-Path -LiteralPath $t)) {
                    $result += [pscustomobject]@{
                        LnkPath = $_.FullName
                        Target  = $t
                        Args    = [string]$sc.Arguments
                    }
                }
            } catch { }
        }
    }
    return $result
}

function Test-HasFlag([string]$ArgText) {
    if ([string]::IsNullOrWhiteSpace($ArgText)) { return $false }
    return ($ArgText -match [regex]::Escape($Flag))
}

function Set-LnkArgs([string]$LnkPath, [string]$NewArgs, [string]$Target, [string]$Desc) {
    $wsh = New-Object -ComObject WScript.Shell
    $sc  = $wsh.CreateShortcut($LnkPath)
    if ($Target) { $sc.TargetPath = $Target }
    $sc.Arguments = $NewArgs
    if ($Desc) { $sc.Description = $Desc }
    if (-not $sc.IconLocation -or $sc.IconLocation -eq ',0') {
        $exe = if ($Target) { $Target } else { $sc.TargetPath }
        if ($exe) { $sc.IconLocation = "$exe,0" }
    }
    $sc.Save()
}

function Invoke-Shortcut {
    param([string]$Chrome)

    Write-Title 'A. 桌面快捷方式加参数'
    Write-Note '作用：从桌面 Chrome 图标启动时带参数。'

    if (-not $Chrome) { Write-Fail '缺少 chrome.exe 路径。'; return }

    if (Get-Process chrome -ErrorAction SilentlyContinue) {
        Write-Warn 'Chrome 正在运行：改完请完全退出 Chrome 再重新打开才生效。'
    }

    $links = @(Get-ChromeShortcuts)
    if ($links.Count -eq 0) {
        Write-Warn '桌面上没找到指向 Chrome 的快捷方式。'
        $ans = Read-Host '  是否在桌面新建一个带参数的 Chrome 快捷方式？(Y/n)'
        if ($ans -and $ans.Trim().ToLower() -eq 'n') { Write-Note '已跳过。'; return }
        $desk = (Get-DesktopDirs) | Select-Object -First 1
        if (-not $desk) { Write-Fail '找不到桌面目录。'; return }
        $newLnk = Join-Path $desk 'Google Chrome (可读本地文件).lnk'
        New-BackupDirs
        Set-LnkArgs -LnkPath $newLnk -NewArgs $Flag -Target $Chrome -Desc 'Chrome（已允许读取本地文件）'
        Write-Ok "已新建：$newLnk"
        return
    }

    $changed = 0
    New-BackupDirs
    foreach ($lk in $links) {
        if (Test-HasFlag $lk.Args) {
            Write-Note "$([IO.Path]::GetFileName($lk.LnkPath)) 已有参数，跳过。"
            continue
        }
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        $name  = [IO.Path]::GetFileNameWithoutExtension($lk.LnkPath)
        Copy-Item -LiteralPath $lk.LnkPath -Destination (Join-Path $LnkBackup "${name}_$stamp.lnk") -Force
        Write-Note "已备份 -> 备份\快捷方式\${name}_$stamp.lnk"

        $newArgs = ($lk.Args.Trim() + ' ' + $Flag).Trim()
        Set-LnkArgs -LnkPath $lk.LnkPath -NewArgs $newArgs -Target $lk.Target -Desc 'Chrome（已允许读取本地文件）'
        Write-Ok "$([IO.Path]::GetFileName($lk.LnkPath)) -> $newArgs"
        $changed++
    }
    if ($changed -gt 0) { Write-Ok "改好 $changed 个。" } else { Write-Note '无需改动。' }
}

# ---------------------------------------------------------------- 关联部分
function Test-IsTextEndpoint {
    # 判断某个 registry path 是不是 Chrome 的 ChromeHTML ProgId
    param([string]$Path)
    try {
        $v = (Get-ItemProperty -LiteralPath "$Path\shell\open\command" -ErrorAction Stop).'(default)'
        if (-not $v) { return $false }
        return ($v -match 'chrome\.exe')
    } catch { return $false }
}

function Get-AssocState {
    # 返回：HKCU 是否有覆盖、HKLM/默认 是否有、各自命令
    param([string]$Hive)  # 'HKCU' or 'HKLM'
    $path = if ($Hive -eq 'HKCU') { "HKCU:\SOFTWARE\Classes\$ProgId" } else { "HKLM:\SOFTWARE\Classes\$ProgId" }
    $cmd = $null
    try { $cmd = (Get-ItemProperty -LiteralPath "$path\shell\open\command" -ErrorAction Stop).'(default)' } catch { }
    return [pscustomobject]@{
        Hive    = $Hive
        Exists  = (Test-Path -LiteralPath $path)
        Cmd     = $cmd
        HasFlag = (Test-HasFlag $cmd)
    }
}

function Install-Assoc {
    param([string]$Chrome, [string]$Hive)   # 'HKCU' | 'HKLM'

    New-BackupDirs
    $stamp   = Get-Date -Format 'yyyyMMdd_HHmmss'
    $regPath = if ($Hive -eq 'HKCU') { "HKCU:\SOFTWARE\Classes\$ProgId" } else { "HKLM:\SOFTWARE\Classes\$ProgId" }
    $regLike = if ($Hive -eq 'HKCU') { "HKCU\SOFTWARE\Classes\$ProgId" } else { "HKLM\SOFTWARE\Classes\$ProgId" }

    # 备份当前 hive 下的现状
    if (Test-Path -LiteralPath $regPath) {
        cmd /c "reg export `"$regLike`" `"$RegBackup\${Hive}_${ProgId}_$stamp.reg`" /y" 2>&1 | Out-Null
        Write-Note "已备份 -> 备份\注册表\${Hive}_${ProgId}_$stamp.reg"
    } else {
        Write-Note "$Hive 下原本没有 $ProgId，还原时会整体删除该键。"
    }

    $newCmd = "`"$Chrome`" $Flag --single-argument %1"

    New-Item -Path "$regPath\shell\open\command" -Force | Out-Null
    Set-ItemProperty -LiteralPath "$regPath\shell\open\command" -Name '(default)' -Value $newCmd
    # 友好名称 + 图标，避免资源管理器里显示异常
    Set-ItemProperty -LiteralPath $regPath -Name '(default)' -Value 'Chrome HTML Document' -ErrorAction SilentlyContinue
    New-Item -Path "$regPath\DefaultIcon" -Force | Out-Null
    Set-ItemProperty -LiteralPath "$regPath\DefaultIcon" -Name '(default)' -Value "$Chrome,0" -ErrorAction SilentlyContinue

    Write-Ok "$Hive 写入成功：$newCmd"
}

function Invoke-AssocUser {
    param([string]$Chrome)
    Write-Title 'B. 双击 html 时带参数（当前用户，免管理员）'
    Write-Note '作用：双击 html 打开的 Chrome 也带参数。这是上一版漏掉的路径。'
    if (-not $Chrome) { Write-Fail '缺少 chrome.exe 路径。'; return }
    if (Get-Process chrome -ErrorAction SilentlyContinue) {
        Write-Warn 'Chrome 正在运行：改完请完全退出 Chrome 再重新打开。'
    }
    Install-Assoc -Chrome $Chrome -Hive 'HKCU'
}

function Invoke-AssocMachine {
    param([string]$Chrome)
    Write-Title 'C. 双击 html 时带参数（所有用户，需管理员）'
    if (-not (Test-IsAdmin)) {
        Write-Fail '需要管理员权限。'
        Write-Note '请关掉本窗口，右键「一键修复-双击运行.bat」-> 以管理员身份运行，再选这一项。'
        Write-Note '或者直接用 B（当前用户），效果一样且不需要提权。'
        return
    }
    if (-not $Chrome) { Write-Fail '缺少 chrome.exe 路径。'; return }
    if (Get-Process chrome -ErrorAction SilentlyContinue) {
        Write-Warn 'Chrome 正在运行：改完请完全退出 Chrome 再重新打开。'
    }
    Install-Assoc -Chrome $Chrome -Hive 'HKLM'
}

# ---------------------------------------------------------------- 还原
function Invoke-Restore {
    Write-Title '还原所有改动'
    $done = 0

    # 1) 快捷方式去掉参数
    foreach ($lk in @(Get-ChromeShortcuts)) {
        if (-not (Test-HasFlag $lk.Args)) { continue }
        New-BackupDirs
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        $name  = [IO.Path]::GetFileNameWithoutExtension($lk.LnkPath)
        Copy-Item -LiteralPath $lk.LnkPath -Destination (Join-Path $LnkBackup "${name}_$stamp.lnk") -Force -ErrorAction SilentlyContinue
        $newArgs = ([regex]::Replace($lk.Args, '\s*' + [regex]::Escape($Flag), '')).Trim()
        Set-LnkArgs -LnkPath $lk.LnkPath -NewArgs $newArgs -Target $lk.Target -Desc 'Chrome'
        Write-Ok "快捷方式已还原：$([IO.Path]::GetFileName($lk.LnkPath))"
        $done++
    }

    # 2) 注册表关联还原
    foreach ($hive in @('HKCU', 'HKLM')) {
        $st = Get-AssocState -Hive $hive
        if (-not $st.Exists) { continue }
        if (-not $st.HasFlag) { continue }

        if ($hive -eq 'HKLM' -and -not (Test-IsAdmin)) {
            Write-Warn 'HKLM 里有参数但当前不是管理员，跳过（请以管理员身份再跑一次）。'
            continue
        }

        $regPath = if ($hive -eq 'HKCU') { "HKCU:\SOFTWARE\Classes\$ProgId" } else { "HKLM:\SOFTWARE\Classes\$ProgId" }
        New-BackupDirs
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        $regLike = if ($hive -eq 'HKCU') { "HKCU\SOFTWARE\Classes\$ProgId" } else { "HKLM\SOFTWARE\Classes\$ProgId" }
        cmd /c "reg export `"$regLike`" `"$RegBackup\${hive}_${ProgId}_restore_$stamp.reg`" /y" 2>&1 | Out-Null

        # 还原策略（不依赖历史记录，靠命令比对，更可靠）：
        #   把当前命令里的 flag 去掉后，若与系统默认(HKLM)命令完全一致，
        #   说明这个 HKCU 覆盖纯粹是"为了加参数"而建的 -> 整键删除，不留空壳。
        #   否则说明用户本来就有自定义覆盖 -> 只去掉 flag，保留其它设置。
        $stripped = ([regex]::Replace($st.Cmd, '\s*' + [regex]::Escape($Flag), '')).Trim()
        $hklmCmd  = $null
        try { $hklmCmd = (Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Classes\$ProgId\shell\open\command" -ErrorAction Stop).'(default)' } catch { }
        $hklmStripped = if ($hklmCmd) { ([regex]::Replace($hklmCmd, '\s*' + [regex]::Escape($Flag), '')).Trim() } else { $null }

        $isPureFlagOverride = ($hive -eq 'HKCU') -and $hklmStripped -and ($stripped -ieq $hklmStripped)

        if ($isPureFlagOverride) {
            Remove-Item -LiteralPath $regPath -Recurse -Force
            Write-Ok "HKCU 关联覆盖已整体删除（回到系统默认，无残留）。"
        } else {
            Set-ItemProperty -LiteralPath "$regPath\shell\open\command" -Name '(default)' -Value $stripped
            Write-Ok "$hive 关联已去掉参数：$stripped"
        }
        $done++
    }

    Write-Host ''
    if ($done -gt 0) {
        Write-Ok "已还原 $done 处。"
        Write-Note '完全退出 Chrome 再打开才生效。'
    } else {
        Write-Note '没有发现需要还原的改动。'
    }
}

# ---------------------------------------------------------------- 状态
function Invoke-Status {
    Write-Title '当前状态'

    $chrome = Find-ChromeExe
    if ($chrome) { Write-Ok "Chrome 程序：$chrome" } else { Write-Warn '没找到 chrome.exe' }
    Write-Note ("管理员权限：" + $(if (Test-IsAdmin) { '是' } else { '否' }))

    Write-Host ''
    Write-Host '  [A] 桌面快捷方式' -ForegroundColor White
    $links = @(Get-ChromeShortcuts)
    if ($links.Count -eq 0) {
        Write-Warn '没找到指向 Chrome 的桌面快捷方式。'
    } else {
        foreach ($lk in $links) {
            $ok = Test-HasFlag $lk.Args
            $s  = if ($ok) { '✅ 已带参数' } else { '❌ 未带参数' }
            $c  = if ($ok) { 'Green' } else { 'Yellow' }
            Write-Host "      $([IO.Path]::GetFileName($lk.LnkPath))  " -NoNewline
            Write-Host $s -ForegroundColor $c
        }
    }

    Write-Host ''
    Write-Host '  [B] 双击 html 的文件关联' -ForegroundColor White
    $anyAssoc = $false
    foreach ($hive in @('HKCU', 'HKLM')) {
        $st = Get-AssocState -Hive $hive
        if (-not $st.Exists) { continue }
        $anyAssoc = $true
        $s = if ($st.HasFlag) { '✅ 已带参数' } else { '❌ 未带参数' }
        $c = if ($st.HasFlag) { 'Green' } else { 'Yellow' }
        Write-Host "      $hive  " -NoNewline
        Write-Host $s -ForegroundColor $c
        Write-Host "        $($st.Cmd)" -ForegroundColor DarkGray
    }
    if (-not $anyAssoc) {
        Write-Note '      没有任何覆盖，双击 html 走系统默认（不带参数）。'
    }

    Write-Host ''
    Write-Host '  [C] 结论' -ForegroundColor White
    $lnkOk   = ($links | Where-Object { Test-HasFlag $_.Args }).Count -gt 0
    $assocOk = $false
    foreach ($hive in @('HKCU', 'HKLM')) {
        $st = Get-AssocState -Hive $hive
        if ($st.Exists -and $st.HasFlag) { $assocOk = $true }
    }
    if ($lnkOk -and $assocOk) {
        Write-Ok '两条路都修好了：从图标启动、双击 html 都能读本地文件。'
    } elseif ($assocOk) {
        Write-Ok '双击 html 已能读本地文件（这才是你日常双击的那个路径）。'
    } elseif ($lnkOk) {
        Write-Warn '只有快捷方式带了参数；双击 html 仍然不带 -> 选 2 修这个。'
    } else {
        Write-Warn '都还没修 -> 选 3 一键全修。'
    }
}

# ---------------------------------------------------------------- 一键全修
function Invoke-All {
    param([string]$Chrome)
    Invoke-Shortcut -Chrome $Chrome
    Invoke-AssocUser -Chrome $Chrome
    Write-Host ''
    Write-Host ('=' * 60) -ForegroundColor DarkCyan
    Write-Ok '全部完成。'
    Write-Note '请完全退出 Chrome（含托盘），再重新双击你的 html。'
    Write-Note '如果 Chrome 提示「不受支持的命令行标记」，点掉 × 即可，不影响使用。'
}

# ---------------------------------------------------------------- 入口
$resolvedChrome = $null
$needChrome = $Action -in @('All', 'Shortcut', 'AssocUser', 'AssocMachine')
if ($needChrome) {
    $resolvedChrome = Resolve-ChromeExe -Given $ChromePath
    if (-not $resolvedChrome) { Write-Fail '没能确定 chrome.exe 位置，操作中止。'; exit 1 }
}

switch ($Action) {
    'All'          { Invoke-All -Chrome $resolvedChrome; exit 0 }
    'Shortcut'     { Invoke-Shortcut -Chrome $resolvedChrome; exit 0 }
    'AssocUser'    { Invoke-AssocUser -Chrome $resolvedChrome; exit 0 }
    'AssocMachine' { Invoke-AssocMachine -Chrome $resolvedChrome; exit 0 }
    'Restore'      { Invoke-Restore; exit 0 }
    'Status'       { Invoke-Status; exit 0 }
}

# 菜单
Write-Title 'Chrome 本地文件访问 一键修复'
Write-Note "参数：$Flag"
Write-Note ("管理员权限：" + $(if (Test-IsAdmin) { '是' } else { '否（选 5 才需要）' }))
Write-Host ''
Write-Host '  1  修桌面快捷方式（从图标启动 Chrome 时生效）' -ForegroundColor White
Write-Host '  2  修双击 html 的关联（当前用户，免管理员）★' -ForegroundColor Cyan
Write-Host '  3  一键全修（1 + 2，推荐）' -ForegroundColor Green
Write-Host '  4  修所有用户的双击关联（需管理员）' -ForegroundColor White
Write-Host '  5  还原所有改动' -ForegroundColor White
Write-Host '  6  查看当前状态' -ForegroundColor White
Write-Host '  0  退出' -ForegroundColor White
Write-Host ''

$choice = Read-Host '请输入序号后回车'
$choice = if ($choice) { $choice.Trim() } else { '' }

if ($choice -in @('1', '2', '3', '4')) {
    $resolvedChrome = Resolve-ChromeExe -Given $ChromePath
    if (-not $resolvedChrome) { Write-Fail '没能确定 chrome.exe 位置，操作中止。'; exit 1 }
}

switch ($choice) {
    '1' { Invoke-Shortcut -Chrome $resolvedChrome }
    '2' { Invoke-AssocUser -Chrome $resolvedChrome }
    '3' { Invoke-All -Chrome $resolvedChrome }
    '4' { Invoke-AssocMachine -Chrome $resolvedChrome }
    '5' { Invoke-Restore }
    '6' { Invoke-Status }
    '0' { Write-Note '已退出。' }
    default { Write-Warn '没听懂这个选项，已退出。再运行一次选 0~6 即可。' }
}
