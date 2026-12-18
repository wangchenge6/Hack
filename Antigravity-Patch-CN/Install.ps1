param(
    [switch]$WithRussian,
    [switch]$NoGui,
    [ValidateSet('gui', 'install', 'restore', 'status', 'cleanup', 'cleanup-list')][string]$Action = 'gui',
    [string]$AppPath
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, PresentationFramework, PresentationCore, WindowsBase

Add-Type -ReferencedAssemblies System.Drawing, System.Windows.Forms, PresentationCore, WindowsBase -TypeDefinition @'
using System;
using System.IO;
using System.Runtime.InteropServices;

public static class RegionPatch {
    public static int Apply(byte[] data) {
        byte[] source = System.Text.Encoding.ASCII.GetBytes("ineligible");
        byte[] target = System.Text.Encoding.ASCII.GetBytes("inexigible");
        int count = 0;
        for (int i = 0; i <= data.Length - source.Length; i++) {
            if (data[i] != source[0]) continue;
            int j = 1;
            while (j < source.Length && data[i + j] == source[j]) j++;
            if (j != source.Length) continue;
            Buffer.BlockCopy(target, 0, data, i, target.Length);
            count++;
            i += source.Length - 1;
        }
        return count;
    }

    private static bool Match(byte[] data, int pos, byte[] pat) {
        for (int j = 0; j < pat.Length; j++) {
            if (data[pos + j] != pat[j]) return false;
        }
        return true;
    }

    // returns [originalCount, patchedCount]
    public static int[] Analyze(string path) {
        byte[] data = File.ReadAllBytes(path);
        byte[] orig = System.Text.Encoding.ASCII.GetBytes("ineligible");
        byte[] patched = System.Text.Encoding.ASCII.GetBytes("inexigible");
        int c1 = 0, c2 = 0;
        for (int i = 0; i <= data.Length - orig.Length; i++) {
            if (data[i] == orig[0] && Match(data, i, orig)) { c1++; i += orig.Length - 1; continue; }
            if (data[i] == patched[0] && Match(data, i, patched)) { c2++; i += patched.Length - 1; }
        }
        return new int[] { c1, c2 };
    }
}

public static class WinRegion {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT r);
    [DllImport("gdi32.dll")] public static extern IntPtr CreateRoundRectRgn(int x1, int y1, int x2, int y2, int w, int h);
    [DllImport("user32.dll")] public static extern int SetWindowRgn(IntPtr hWnd, IntPtr hRgn, bool bRedraw);
    public static void ApplyRound(IntPtr hwnd, int radiusPx) {
        RECT r;
        if (!GetWindowRect(hwnd, out r)) return;
        int w = r.R - r.L, h = r.B - r.T;
        if (w <= 0 || h <= 0) return;
        IntPtr hr = CreateRoundRectRgn(0, 0, w + 1, h + 1, radiusPx * 2, radiusPx * 2);
        SetWindowRgn(hwnd, hr, true);
    }
}
'@

$script:LogCallback = $null
function Emit([string]$msg) {
    Write-Host $msg
    if ($script:LogCallback) { try { & $script:LogCallback $msg } catch {} }
}

function Get-FileSha256([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($Path)
    try {
        ([BitConverter]::ToString($sha.ComputeHash($stream)) -replace '-', '').ToLowerInvariant()
    } finally {
        $stream.Dispose()
        $sha.Dispose()
    }
}

function Get-AppVersion([string]$Dir) {
    $info = (Get-Item -LiteralPath (Join-Path $Dir 'Antigravity.exe')).VersionInfo
    return ('{0}.{1}.{2}' -f $info.ProductMajorPart, $info.ProductMinorPart, $info.ProductBuildPart)
}

function Get-ServerState([string]$Server) {
    $c = [RegionPatch]::Analyze($Server)
    $orig = [int]$c[0]; $patched = [int]$c[1]
    $state = 'unknown'
    if ($orig -gt 0 -and $patched -eq 0) { $state = 'original' }
    elseif ($orig -eq 0 -and $patched -gt 0) { $state = 'patched' }
    elseif ($orig -gt 0 -and $patched -gt 0) { $state = 'mixed' }
    return @{ State = $state; Original = $orig; Patched = $patched }
}

function Test-AntigravityDir([string]$Dir) {
    if ([string]::IsNullOrWhiteSpace($Dir)) { return $false }
    try {
        $resolved = [IO.Path]::GetFullPath($Dir.Trim()).TrimEnd('\')
        return ((Test-Path -LiteralPath (Join-Path $resolved 'Antigravity.exe')) -and
                (Test-Path -LiteralPath (Join-Path $resolved 'resources\bin\language_server.exe')) -and
                (Test-Path -LiteralPath (Join-Path $resolved 'resources\app.asar')))
    } catch {
        return $false
    }
}

function Resolve-AntigravityDirCandidate([string]$RawPath) {
    if ([string]::IsNullOrWhiteSpace($RawPath)) { return '' }
    $clean = $RawPath.Trim()
    if ($clean.StartsWith('"')) {
        $endQ = $clean.IndexOf('"', 1)
        if ($endQ -gt 1) { $clean = $clean.Substring(1, $endQ - 1) }
    } elseif ($clean -match '^([^,]+\.(?:exe|cmd|bat))(?:\s|,|$)') {
        $clean = $Matches[1]
    }
    $clean = $clean.Trim('"', ' ')
    if ([string]::IsNullOrWhiteSpace($clean)) { return '' }
    try {
        if (Test-Path -LiteralPath $clean -PathType Leaf) { $clean = Split-Path -Parent $clean }
    } catch { return '' }

    $cur = $clean
    for ($depth = 0; $depth -lt 3 -and -not [string]::IsNullOrWhiteSpace($cur); $depth++) {
        if (Test-AntigravityDir $cur) { return ([IO.Path]::GetFullPath($cur).TrimEnd('\')) }
        $cur = Split-Path -Parent $cur
    }
    return ''
}

function Find-AntigravityLocation {
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $candidates = New-Object 'System.Collections.Generic.List[string]'
    $add = {
        param([string]$v)
        if (-not [string]::IsNullOrWhiteSpace($v) -and $seen.Add($v)) { [void]$candidates.Add($v) }
    }

    foreach ($p in @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Antigravity'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Antigravity IDE'),
        (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Programs\Antigravity'),
        (Join-Path $env:ProgramFiles 'Antigravity'),
        (Join-Path ${env:ProgramFiles(x86)} 'Antigravity'),
        (Join-Path $env:ProgramW6432 'Antigravity'),
        'C:\Antigravity', 'D:\Antigravity', 'D:\Programs\Antigravity'
    )) { & $add $p }

    try {
        $procs = if (Get-Command Get-CimInstance -ErrorAction SilentlyContinue) {
            Get-CimInstance Win32_Process -Filter "Name='Antigravity.exe'" -ErrorAction SilentlyContinue
        } else {
            Get-WmiObject Win32_Process -Filter "Name='Antigravity.exe'" -ErrorAction SilentlyContinue
        }
        foreach ($proc in $procs) { & $add $proc.ExecutablePath }
    } catch {}

    foreach ($regRoot in @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )) {
        try {
            $entries = Get-ItemProperty -Path $regRoot -ErrorAction SilentlyContinue | Where-Object {
                $_.PSChildName -like '*Antigravity*' -or $_.DisplayName -like '*Antigravity*'
            }
            foreach ($entry in $entries) {
                foreach ($val in @($entry.InstallLocation, $entry.DisplayIcon, $entry.UninstallString)) { & $add $val }
            }
        } catch {}
    }

    foreach ($appKey in @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\Antigravity.exe',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\App Paths\Antigravity.exe'
    )) {
        try {
            $ap = Get-ItemProperty -LiteralPath $appKey -ErrorAction SilentlyContinue
            if ($ap) { foreach ($val in @($ap.'(default)', $ap.Path)) { & $add $val } }
        } catch {}
    }

    foreach ($cmdName in @('Antigravity.exe', 'antigravity')) {
        try {
            $cmd = Get-Command $cmdName -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($cmd) { & $add $cmd.Source }
        } catch {}
    }

    try {
        $shell = New-Object -ComObject WScript.Shell
        foreach ($lnkRoot in @(
            (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),
            (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),
            ([Environment]::GetFolderPath('Desktop')),
            ([Environment]::GetFolderPath('CommonDesktopDirectory'))
        )) {
            if ([string]::IsNullOrWhiteSpace($lnkRoot) -or -not (Test-Path -LiteralPath $lnkRoot)) { continue }
            $lnks = Get-ChildItem -LiteralPath $lnkRoot -Filter '*Antigravity*.lnk' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 8
            foreach ($lnk in $lnks) {
                try { & $add ($shell.CreateShortcut($lnk.FullName).TargetPath) } catch {}
            }
        }
    } catch {}

    foreach ($raw in $candidates) {
        $resolved = Resolve-AntigravityDirCandidate $raw
        if (-not [string]::IsNullOrWhiteSpace($resolved)) {
            return [pscustomobject]@{ Found = $true; Path = $resolved }
        }
    }
    return [pscustomobject]@{ Found = $false; Path = '' }
}

function Get-BackupDir([string]$TargetApp) {
    $ver = Get-AppVersion $TargetApp
    $root = Join-Path (Join-Path $PSScriptRoot 'backup') $ver
    $defaultApp = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'Programs\Antigravity')).TrimEnd('\')
    $resolved = [IO.Path]::GetFullPath($TargetApp).TrimEnd('\')
    if ($resolved.Equals($defaultApp, [StringComparison]::OrdinalIgnoreCase)) { return $root }
    $bytes = [Text.Encoding]::UTF8.GetBytes($resolved.ToLowerInvariant())
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $hex = ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').ToLowerInvariant().Substring(0, 12)
    } finally { $sha.Dispose() }
    return (Join-Path $root ('custom-' + $hex))
}

function Get-LegacyBackupDir([string]$TargetApp) {
    $ver = Get-AppVersion $TargetApp
    $root = Join-Path $env:LOCALAPPDATA ('Antigravity-RU-Patcher\backups\' + $ver)
    $defaultApp = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'Programs\Antigravity')).TrimEnd('\')
    $resolved = [IO.Path]::GetFullPath($TargetApp).TrimEnd('\')
    if ($resolved.Equals($defaultApp, [StringComparison]::OrdinalIgnoreCase)) { return $root }
    $bytes = [Text.Encoding]::UTF8.GetBytes($resolved.ToLowerInvariant())
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $hex = ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').ToLowerInvariant().Substring(0, 12)
    } finally { $sha.Dispose() }
    return (Join-Path $root ('custom-' + $hex))
}

function Ensure-LocalBackup([string]$TargetApp) {
    $local = Get-BackupDir $TargetApp
    if (-not (Test-Path -LiteralPath $local -PathType Container)) {
        $legacy = Get-LegacyBackupDir $TargetApp
        if (Test-Path -LiteralPath $legacy -PathType Container) {
            New-Item -ItemType Directory -Force -Path $local | Out-Null
            Get-ChildItem -LiteralPath $legacy -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
                Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $local $_.Name) -Force
            }
            Emit ('已把旧位置备份迁移到脚本目录: ' + $local)
        }
    }
    return $local
}

function Get-OldBackupCandidates([string]$TargetApp) {
    $cands = New-Object System.Collections.ArrayList
    $currentVer = ''
    try {
        if ($TargetApp -and (Test-Path -LiteralPath (Join-Path $TargetApp 'Antigravity.exe'))) { $currentVer = Get-AppVersion $TargetApp }
    } catch {}
    $addDir = {
        param([string]$dir, [string]$label)
        if (Test-Path -LiteralPath $dir -PathType Container) {
            $sum = (Get-ChildItem -LiteralPath $dir -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
            if ($null -eq $sum) { $sum = 0 }
            [void]$cands.Add([pscustomobject]@{ Path = $dir; Label = $label; Size = [int64]$sum })
        }
    }
    if (-not $currentVer) {
        # 未检测到当前版本时只允许清理冲突清理备份，绝不猜删版本备份
        $localConf = Join-Path $localRoot 'conflicts'
        if (Test-Path -LiteralPath $localConf -PathType Container) {
            Get-ChildItem -LiteralPath $localConf -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object {
                & $addDir $_.FullName ('冲突清理旧备份: ' + $_.Name)
            }
        }
    } else {
        $localRoot = Join-Path $PSScriptRoot 'backup'
        if (Test-Path -LiteralPath $localRoot -PathType Container) {
            Get-ChildItem -LiteralPath $localRoot -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object {
                if ($_.Name -eq 'conflicts') {
                    Get-ChildItem -LiteralPath $_.FullName -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object {
                        & $addDir $_.FullName ('冲突清理旧备份: ' + $_.Name)
                    }
                } elseif ($_.Name -eq $currentVer) {
                    # current version backup: keep
                } else {
                    & $addDir $_.FullName ('脚本目录旧版本备份: ' + $_.Name)
                }
            }
        }
        $legacyRoot = Join-Path $env:LOCALAPPDATA 'Antigravity-RU-Patcher\backups'
        if (Test-Path -LiteralPath $legacyRoot -PathType Container) {
            Get-ChildItem -LiteralPath $legacyRoot -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object {
                if ($_.Name -eq $currentVer) {
                    $localCur = Join-Path $localRoot $currentVer
                    if (Test-Path -LiteralPath $localCur -PathType Container) {
                        & $addDir $_.FullName ('已迁移的旧位置备份: ' + $_.Name)
                    }
                } else {
                    & $addDir $_.FullName ('旧位置旧版本备份: ' + $_.Name)
                }
            }
        }
    }
    $legacyConf = Join-Path $env:LOCALAPPDATA 'Antigravity-RU-Patcher\conflicts-backup'
    if (Test-Path -LiteralPath $legacyConf -PathType Container) {
        Get-ChildItem -LiteralPath $legacyConf -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object {
            & $addDir $_.FullName ('旧位置冲突清理备份: ' + $_.Name)
        }
    }
    return $cands
}

function Invoke-OldBackupCleanup([string]$TargetApp, [bool]$Force) {
    $cands = @(Get-OldBackupCandidates $TargetApp)
    if ($cands.Count -eq 0) { Emit '没有可清理的旧备份。'; return }
    $totalBytes = 0
    foreach ($c in $cands) { $totalBytes += $c.Size }
    Emit ("发现可清理旧备份 $($cands.Count) 项，约 " + [math]::Round($totalBytes / 1MB, 2) + ' MB：')
    foreach ($c in $cands) {
        Emit ('  - ' + $c.Label + ' | ' + [math]::Round($c.Size / 1MB, 2) + ' MB | ' + $c.Path)
    }
    if (-not $Force) {
        $preview = @($cands | ForEach-Object { '• ' + $_.Label }) -join "`r`n"
        $msg = "确认删除以下旧备份？`r`n`r`n$preview`r`n`r`n共 $($cands.Count) 项，约 $([math]::Round($totalBytes / 1MB, 2)) MB；当前版本的有效备份会保留。"
        if ([System.Windows.Forms.MessageBox]::Show($msg, '清理旧备份', 'YesNo', 'Question') -ne [System.Windows.Forms.DialogResult]::Yes) {
            Emit '已取消清理。'
            return
        }
    }
    $ok = 0; $fail = 0
    foreach ($c in $cands) {
        try {
            Remove-Item -LiteralPath $c.Path -Recurse -Force -ErrorAction Stop
            $ok++
            Emit ('已删除: ' + $c.Path)
        } catch {
            $fail++
            Emit ('[错误] 删除失败 ' + $c.Path + ': ' + $_.Exception.Message)
        }
    }
    Emit ("旧备份清理完成：删除 $ok 项，失败 $fail 项。")
}

function Test-AppTarget([string]$TargetApp, [bool]$AllowRunning = $false) {
    if ([string]::IsNullOrWhiteSpace($TargetApp)) {
        throw '未找到 Antigravity 的位置。请选择 Antigravity.exe 所在文件夹。'
    }
    $exe = Join-Path $TargetApp 'Antigravity.exe'
    $server = Join-Path $TargetApp 'resources\bin\language_server.exe'
    $asar = Join-Path $TargetApp 'resources\app.asar'
    if (!(Test-Path -LiteralPath $exe) -or !(Test-Path -LiteralPath $server) -or !(Test-Path -LiteralPath $asar)) {
        throw '所选文件夹中未找到 Antigravity 安装（需要 Antigravity.exe、resources\app.asar、language_server.exe）。'
    }
    $v = Get-AppVersion $TargetApp
    if (-not $AllowRunning) {
        $resolvedRoot = ([IO.Path]::GetFullPath($TargetApp).TrimEnd('\') + '\').ToLowerInvariant()
        $procs = if (Get-Command Get-CimInstance -ErrorAction SilentlyContinue) {
            Get-CimInstance Win32_Process -Filter "Name='Antigravity.exe' OR Name='language_server.exe'" -ErrorAction SilentlyContinue
        } else {
            Get-WmiObject Win32_Process -Filter "Name='Antigravity.exe' OR Name='language_server.exe'" -ErrorAction SilentlyContinue
        }
        foreach ($p in @($procs)) {
            if ($p -and (-not $p.ExecutablePath -or $p.ExecutablePath.ToLowerInvariant().StartsWith($resolvedRoot))) {
                throw '请关闭 Antigravity 后再次点击按钮。'
            }
        }
    }
    return @{ App = $TargetApp; Exe = $exe; Server = $server; Asar = $asar; Version = $v }
}

function Test-WriteAccess([string[]]$Directories) {
    foreach ($dir in $Directories) {
        $probe = Join-Path $dir ('.agy-write-test-' + [guid]::NewGuid().ToString('N') + '.tmp')
        try {
            [IO.File]::WriteAllBytes($probe, [byte[]]@(1))
            Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        } catch [UnauthorizedAccessException] {
            throw "没有写入 «$dir» 的权限。请关闭 Antigravity，或以管理员身份运行安装程序。"
        } catch {
            throw "无法检查对 «$dir» 的写入权限：$($_.Exception.Message)"
        }
    }
}

function Replace-File([string]$Source, [string]$Destination) {
    $temp = Join-Path (Split-Path -Parent $Destination) ([guid]::NewGuid().ToString() + '.tmp')
    try {
        [IO.File]::Copy($Source, $temp, $false)
        [IO.File]::Replace($temp, $Destination, [NullString]::Value)
    } finally {
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
    }
}

function Invoke-PatchInstall([string]$TargetApp, [bool]$Russian, [string]$KitRoot) {
    $t = Test-AppTarget $TargetApp
    $server = $t.Server
    $asar = $t.Asar
    $backup = Ensure-LocalBackup $TargetApp
    $st = Get-ServerState $server
    if ($st.State -eq 'patched') {
        return "区域补丁已安装（$($st.Patched) 处），无需重复操作。"
    }
    if ($st.State -eq 'unknown') {
        throw 'language_server.exe 中未找到 ineligible 区域特征字符串，无法应用补丁。'
    }
    if ($st.State -eq 'mixed') {
        throw 'language_server.exe 处于混合状态（同时存在 ineligible / inexigible），请先还原或重装 Antigravity。'
    }

    Test-WriteAccess @((Split-Path -Parent $server), (Split-Path -Parent $asar))
    New-Item -ItemType Directory -Force -Path $backup | Out-Null

    $originalServer = Join-Path $backup 'language_server.original'
    if (Test-Path -LiteralPath $originalServer) {
        $bst = Get-ServerState $originalServer
        if ($bst.State -ne 'original') { throw '已有备份不是原始区域组件，请删除备份后重试。' }
    } else {
        Copy-Item -LiteralPath $server -Destination $originalServer -Force
    }

    $originalAsar = Join-Path $backup 'app.asar.original'
    $stagedAsar = $null
    if ($Russian) {
        $nodeExe = Join-Path $KitRoot 'runtime\node.exe'
        $locSrc = Join-Path $KitRoot 'localization'
        if (!(Test-Path -LiteralPath $nodeExe) -or !(Test-Path -LiteralPath (Join-Path $locSrc 'localize.cjs'))) {
            throw '未找到本地化文件。请完整解压 ZIP 压缩包后重试。'
        }
    }

    $work = Join-Path ([IO.Path]::GetTempPath()) ('agy-ru-' + [guid]::NewGuid().ToString())
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        $stagedServer = Join-Path $work 'language_server.patched'
        $data = [IO.File]::ReadAllBytes($server)
        $count = [RegionPatch]::Apply($data)
        if ($count -le 0) { throw '区域组件未找到可替换字符串。' }
        [IO.File]::WriteAllBytes($stagedServer, $data)

        if ($Russian) {
            if (!(Test-Path -LiteralPath $originalAsar)) { Copy-Item -LiteralPath $asar -Destination $originalAsar -Force }
            $localizer = Join-Path $work 'localization'
            Copy-Item -LiteralPath $locSrc -Destination $localizer -Recurse
            $fakeApp = Join-Path $work 'app'
            New-Item -ItemType Directory -Force -Path (Join-Path $fakeApp 'resources') | Out-Null
            Copy-Item -LiteralPath $originalAsar -Destination (Join-Path $fakeApp 'resources\app.asar')
            $outText = & $nodeExe (Join-Path $localizer 'localize.cjs') build $fakeApp 2>&1
            if ($LASTEXITCODE -ne 0) { throw ("无法准备界面翻译。 " + ($outText | Out-String)) }
            $stagedAsar = Join-Path $localizer ('backups\' + $t.Version + '\app.asar.preview')
            if (!(Test-Path -LiteralPath $stagedAsar)) { throw '翻译构建未生成 app.asar.preview。' }
        }

        $rollbackServer = Join-Path $work 'server.rollback'
        Copy-Item -LiteralPath $server -Destination $rollbackServer -Force
        $rollbackAsar = Join-Path $work 'asar.rollback'
        if ($stagedAsar) { Copy-Item -LiteralPath $asar -Destination $rollbackAsar -Force }

        try {
            if ($stagedAsar) { Replace-File $stagedAsar $asar }
            Replace-File $stagedServer $server
        } catch {
            if ($stagedAsar -and (Test-Path -LiteralPath $rollbackAsar)) { Replace-File $rollbackAsar $asar }
            Replace-File $rollbackServer $server
            throw
        }
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }

    if ($Russian) { return "区域补丁与界面翻译已安装（替换 $count 处），可以打开 Antigravity。" }
    return "区域补丁已安装（替换 $count 处），可以打开 Antigravity。"
}

function Invoke-PatchRestore([string]$TargetApp, [bool]$Russian) {
    $t = Test-AppTarget $TargetApp
    $server = $t.Server
    $asar = $t.Asar
    $backup = Ensure-LocalBackup $TargetApp

    $st = Get-ServerState $server
    $restored = $false
    if ($st.State -eq 'original') {
        # already original; only check interface backup restore below
    } elseif ($st.State -eq 'patched' -or $st.State -eq 'mixed') {
        $savedServer = Join-Path $backup 'language_server.original'
        if (!(Test-Path -LiteralPath $savedServer)) {
            throw '备份中未找到原始区域组件。请重装 Antigravity 后重试。'
        }
        $bst = Get-ServerState $savedServer
        if ($bst.State -ne 'original') { throw '备份不是有效的原始区域组件。' }
        Test-WriteAccess @((Split-Path -Parent $server), (Split-Path -Parent $asar))
        Replace-File $savedServer $server
        $restored = $true
    } else {
        throw 'language_server.exe 中未找到区域特征字符串，无法判断状态。'
    }

    $restoredAsar = $false
    $savedAsar = Join-Path $backup 'app.asar.original'
    if (Test-Path -LiteralPath $savedAsar) {
        try {
            if ((Get-FileSha256 $savedAsar) -ne (Get-FileSha256 $asar)) {
                Test-WriteAccess @((Split-Path -Parent $asar))
                Replace-File $savedAsar $asar
                $restoredAsar = $true
            }
        } catch {}
    }
    if ($restored -or $restoredAsar) { return '已恢复 Antigravity 的原始文件。' }
    return 'Antigravity 当前已是原始文件。'
}

function Get-InstallStatus([string]$TargetApp) {
    try {
        $t = Test-AppTarget $TargetApp $true
        $st = Get-ServerState $t.Server
        $reg = switch ($st.State) {
            'patched'  { "已打补丁（$($st.Patched) 处）" }
            'original' { "原版（$($st.Original) 处 ineligible）" }
            'mixed'    { "混合状态（ineligible $($st.Original) / inexigible $($st.Patched)）" }
            default    { '未找到区域特征' }
        }
        return @{ Ok = $true; Text = "已找到：Antigravity $($t.Version)（$reg）"; Version = $t.Version; Server = $st }
    } catch {
        return @{ Ok = $false; Text = $_.Exception.Message }
    }
}

$explicitPath = -not [string]::IsNullOrWhiteSpace($AppPath)
$detected = if ($explicitPath) {
    $r = Resolve-AntigravityDirCandidate $AppPath
    if ([string]::IsNullOrWhiteSpace($r)) { [pscustomobject]@{ Found = $false; Path = $AppPath } }
    else { [pscustomobject]@{ Found = $true; Path = $r } }
} else { Find-AntigravityLocation }
$targetDir = $detected.Path

if ($Action -ne 'gui') {
    switch ($Action) {
        'install' { Write-Output (Invoke-PatchInstall $targetDir ([bool]$WithRussian) $PSScriptRoot) }
        'restore' { Write-Output (Invoke-PatchRestore $targetDir ([bool]$WithRussian)) }
        'status'  {
            $st = Get-InstallStatus $targetDir
            Write-Output $st.Text
            if (-not $st.Ok) { exit 1 }
        }
        'cleanup' { Invoke-OldBackupCleanup $targetDir $true }
        'cleanup-list' {
            $cands = @(Get-OldBackupCandidates $targetDir)
            if ($cands.Count -eq 0) { Write-Output '没有可清理的旧备份。' }
            else {
                foreach ($c in $cands) {
                    Write-Output ('  - ' + $c.Label + ' | ' + [math]::Round($c.Size / 1MB, 2) + ' MB | ' + $c.Path)
                }
            }
        }
    }
    return
}

if ($NoGui) { return }

# ---------------- WPF UI (Typora-Patch style) ----------------
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Antigravity 去限制补丁" Width="680" Height="560"
        WindowStyle="None" Background="White" ResizeMode="NoResize"
        WindowStartupLocation="CenterScreen">
  <Window.Resources>
    <Style x:Key="DarkBtn" TargetType="Button">
      <Setter Property="Background" Value="#111827"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="9" Padding="18,0">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Opacity" Value="0.85"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="bd" Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="LightBtn" TargetType="Button" BasedOn="{StaticResource DarkBtn}">
      <Setter Property="Background" Value="#F3F4F6"/>
      <Setter Property="Foreground" Value="#111827"/>
    </Style>
    <Style x:Key="CloseBtnStyle" TargetType="Button">
      <Setter Property="Background" Value="#FEE2E2"/>
      <Setter Property="Foreground" Value="#DC2626"/>
      <Setter Property="FontSize" Value="20"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="18">
              <TextBlock Text="{TemplateBinding Content}" Foreground="{TemplateBinding Foreground}"
                         FontSize="{TemplateBinding FontSize}" FontWeight="Bold"
                         HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-2,0,0"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#DC2626"/>
                <Setter Property="Foreground" Value="White"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <Border CornerRadius="18" Background="White" BorderBrush="#E5E7EB" BorderThickness="1" ClipToBounds="True" SnapsToDevicePixels="True">
    <Grid Margin="24,20,24,20">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>

      <Grid Grid.Row="0" Background="Transparent">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <StackPanel Grid.Column="0" Background="Transparent">
          <TextBlock Text="Antigravity 去限制补丁" FontSize="20" FontWeight="Bold" Foreground="#111827"/>
          <TextBlock Text="绕过区域资格检查 · 不限版本 · 自动定位安装目录" FontSize="12" Foreground="#6B7280" Margin="0,4,0,0"/>
        </StackPanel>
        <Button x:Name="OldBackupBtn" Grid.Column="1" Content="旧备份清理…" Height="32" Margin="0,0,10,0" Padding="12,0"
                VerticalAlignment="Top" Style="{StaticResource LightBtn}" FontSize="12" ToolTip="清理旧版本/旧位置遗留的备份，保留当前版本备份"/>
        <Button x:Name="CloseBtn" Grid.Column="2" Width="36" Height="36" VerticalAlignment="Top"
                Style="{StaticResource CloseBtnStyle}" Content="×" ToolTip="关闭"/>
      </Grid>

      <Grid Grid.Row="1" Margin="0,18,0,0">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <StackPanel Grid.Column="0">
          <TextBlock Text="Antigravity 安装目录" FontSize="12" Foreground="#6B7280" Margin="2,0,0,6"/>
          <TextBox x:Name="PathBox" Height="38" FontSize="13" Padding="10,0" VerticalContentAlignment="Center"
                   BorderBrush="#D1D5DB" BorderThickness="1" Background="White" Foreground="#111827"/>
        </StackPanel>
        <Button x:Name="BrowseBtn" Grid.Column="1" Content="浏览..." Width="90" Height="38" Margin="10,22,0,0"
                Style="{StaticResource LightBtn}"/>
      </Grid>

      <Grid Grid.Row="2" Margin="0,18,0,0">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <Button x:Name="InstallBtn" Grid.Column="0" Content="安装补丁" Height="46" Style="{StaticResource DarkBtn}"/>
        <Button x:Name="RestoreBtn" Grid.Column="1" Content="还原原版" Height="46" Width="118" Margin="12,0,0,0"
                Style="{StaticResource LightBtn}"/>
        <Button x:Name="StatusBtn" Grid.Column="2" Content="查看状态" Height="46" Width="118" Margin="12,0,0,0"
                Style="{StaticResource LightBtn}"/>
      </Grid>

      <Border Grid.Row="3" Margin="0,18,0,0" CornerRadius="10" Background="#F9FAFB" BorderBrush="#E5E7EB" BorderThickness="1">
        <TextBox x:Name="LogBox" Background="Transparent" BorderThickness="0" FontFamily="Consolas,Microsoft YaHei"
                 FontSize="12" Foreground="#374151" IsReadOnly="True" TextWrapping="Wrap"
                 VerticalScrollBarVisibility="Auto" Padding="12" Margin="2"/>
      </Border>

      <TextBlock x:Name="FooterText" Grid.Row="4" Margin="2,14,0,0" FontSize="11" Foreground="#9CA3AF"
                 Text="备份位置：脚本同目录 backup\（已忽略，不会上传 GitHub）  ·  安装前请关闭 Antigravity"/>
    </Grid>
  </Border>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$win = [Windows.Markup.XamlReader]::Load($reader)

$PathBox = $win.FindName('PathBox')
$LogBox = $win.FindName('LogBox')
$InstallBtn = $win.FindName('InstallBtn')
$RestoreBtn = $win.FindName('RestoreBtn')
$StatusBtn = $win.FindName('StatusBtn')
$BrowseBtn = $win.FindName('BrowseBtn')
$CloseBtn = $win.FindName('CloseBtn')
$OldBackupBtn = $win.FindName('OldBackupBtn')

if ($targetDir) { $PathBox.Text = $targetDir }

$win.Add_Loaded({
    try {
        $helper = New-Object System.Windows.Interop.WindowInteropHelper($win)
        $dpi = [System.Windows.Media.VisualTreeHelper]::GetDpi($win).PixelsPerInchX / 96.0
        $rpx = [int][Math]::Round(18 * $dpi)
        [WinRegion]::ApplyRound($helper.Handle, $rpx)
    } catch {}
})
function Test-InteractiveAncestor($node) {
    $cur = $node
    while ($null -ne $cur) {
        if ($cur -is [System.Windows.Controls.Primitives.ButtonBase] -or
            $cur -is [System.Windows.Controls.Primitives.TextBoxBase]) {
            return $true
        }
        if ($cur -is [System.Windows.Media.Visual] -or $cur -is [System.Windows.Media.Media3D.Visual3D]) {
            $cur = [System.Windows.Media.VisualTreeHelper]::GetParent($cur)
        } elseif ($cur -is [System.Windows.DependencyObject]) {
            $cur = [System.Windows.LogicalTreeHelper]::GetParent($cur)
        } else {
            break
        }
    }
    return $false
}

$win.Add_MouseLeftButtonDown({
    try {
        if ($_.Handled -or $_.ChangedButton -ne [System.Windows.Input.MouseButton]::Left -or
            $_.ButtonState -ne [System.Windows.Input.MouseButtonState]::Pressed) { return }
        if (Test-InteractiveAncestor $_.OriginalSource) { return }
        $win.DragMove()
    } catch {}
})
$CloseBtn.Add_Click({ $win.Close() })

$script:LogBox = $LogBox
$script:Win = $win

$logCb = {
    param($m)
    $script:LogBox.AppendText($m + "`r`n")
    $script:LogBox.ScrollToEnd()
    try { [System.Windows.Forms.Application]::DoEvents() } catch {}
}

$BrowseBtn.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = '选择 Antigravity 安装目录（含 Antigravity.exe）'
    $dlg.ShowNewFolderButton = $false
    $cur = $PathBox.Text.Trim()
    if ($cur -and (Test-Path -LiteralPath $cur)) { $dlg.SelectedPath = $cur }
    elseif (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'Programs')) { $dlg.SelectedPath = Join-Path $env:LOCALAPPDATA 'Programs' }
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $picked = $dlg.SelectedPath
        $norm = Resolve-AntigravityDirCandidate $picked
        if ($norm) { $picked = $norm }
        $PathBox.Text = $picked
        $script:LogCallback = $logCb
        Emit (Get-InstallStatus $picked).Text
        $script:LogCallback = $null
    }
})

function Invoke-UiAction([string]$act) {
    $script:LogCallback = $logCb
    $InstallBtn.IsEnabled = $false; $RestoreBtn.IsEnabled = $false; $StatusBtn.IsEnabled = $false; $BrowseBtn.IsEnabled = $false
    $OldBackupBtn.IsEnabled = $false
    try {
        $path = $PathBox.Text.Trim()
        if ($act -eq 'install') {
            Emit ('安装区域补丁 -> ' + $path)
            Emit (Invoke-PatchInstall $path ([bool]$WithRussian) $PSScriptRoot)
            Emit '=== 安装完成，同时刷新了状态 ==='
            Emit (Get-InstallStatus $path).Text
        } elseif ($act -eq 'restore') {
            Emit ('还原原版 -> ' + $path)
            Emit (Invoke-PatchRestore $path ([bool]$WithRussian))
            Emit '=== 还原完成，同时刷新了状态 ==='
            Emit (Get-InstallStatus $path).Text
        } elseif ($act -eq 'cleanup') {
            $cp = $path
            if (-not $cp) {
                $d = Find-AntigravityLocation
                if ($d.Found) { $cp = $d.Path }
            }
            Emit '检查旧备份...'
            Invoke-OldBackupCleanup $cp $false
        } else {
            Emit (Get-InstallStatus $path).Text
        }
    } catch {
        Emit ('[错误] ' + $_.Exception.Message)
    } finally {
        $InstallBtn.IsEnabled = $true; $RestoreBtn.IsEnabled = $true; $StatusBtn.IsEnabled = $true; $BrowseBtn.IsEnabled = $true
        $OldBackupBtn.IsEnabled = $true
        try { [System.Windows.Forms.Application]::DoEvents() } catch {}
        $script:LogCallback = $null
    }
}

$InstallBtn.Add_Click({ Invoke-UiAction 'install' })
$RestoreBtn.Add_Click({ Invoke-UiAction 'restore' })
$StatusBtn.Add_Click({ Invoke-UiAction 'status' })
$OldBackupBtn.Add_Click({ Invoke-UiAction 'cleanup' })

$script:LogCallback = $logCb
if ($targetDir) {
    Emit (Get-InstallStatus $targetDir).Text
    if ($WithRussian -and -not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'localization\localize.cjs'))) {
        Emit '[提示] 当前包未包含 localization 目录，将仅安装区域补丁（不翻译界面）。'
    }
} else {
    Emit '未找到 Antigravity 安装目录，请点击「浏览...」手动选择 Antigravity.exe 所在文件夹。'
}
Emit ''
Emit '点击「安装补丁」开始：将 language_server.exe 中的 ineligible 替换为 inexigible（不再限制版本）。'
$script:LogCallback = $null

[void]$win.ShowDialog()
