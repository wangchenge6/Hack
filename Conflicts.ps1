param(
    [switch]$ReadOnly,
    [switch]$AutoSelect,
    [string]$AppPath
)
# Optional legacy Antigravity mod / DNS-patch detector. Changes nothing without explicit user confirmation.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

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

function Normalize-FullPath([string]$RawPath) {
    if ([string]::IsNullOrWhiteSpace($RawPath)) { return '' }
    $clean = $RawPath.Trim()
    if ($clean.StartsWith('"')) {
        $q = $clean.IndexOf('"', 1)
        if ($q -gt 1) { $clean = $clean.Substring(1, $q - 1) }
    } elseif ($clean -match '^([^,]+\.exe)(?:\s|,|$)') {
        $clean = $Matches[1]
    }
    $clean = $clean.Trim('"', ' ')
    try { return ([IO.Path]::GetFullPath($clean).TrimEnd('\')) } catch { return '' }
}

function Test-IsReparsePoint([string]$Path) {
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        return (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)
    } catch {
        return $true
    }
}

function Get-Win32Processes([string]$Filter) {
    if (Get-Command Get-CimInstance -ErrorAction SilentlyContinue) {
        return @(Get-CimInstance Win32_Process -Filter $Filter -ErrorAction Stop)
    }
    return @(Get-WmiObject Win32_Process -Filter $Filter -ErrorAction Stop)
}

function Get-DirSnapshot([string]$DirPath) {
    $files = @(Get-ChildItem -LiteralPath $DirPath -Recurse -File -Force -ErrorAction SilentlyContinue)
    $names = @($files | Sort-Object FullName | ForEach-Object { $_.Name + ':' + $_.Length })
    return ("$($files.Count)|" + ($names -join ';'))
}

$oldTasks = @('AG Unlocker DNS', 'AG Unlocker Watchdog')

$progDataAGUnlocker = [IO.Path]::GetFullPath((Join-Path $env:ProgramData 'AGUnlocker')).TrimEnd('\')
$progDataBypassRu   = [IO.Path]::GetFullPath((Join-Path $env:ProgramData 'AntigravityBypassRussia')).TrimEnd('\')
$localAGUnlocker    = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'AGUnlocker')).TrimEnd('\')
$localBypass        = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'AntigravityBypass')).TrimEnd('\')
$localAgyUnlock     = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'agy-unlock')).TrimEnd('\')

$helper = [IO.Path]::GetFullPath((Join-Path $progDataAGUnlocker 'ag_dns.exe'))
$knownHelpers = @(
    $helper,
    [IO.Path]::GetFullPath((Join-Path $progDataBypassRu 'ag_dns.exe')),
    [IO.Path]::GetFullPath((Join-Path $localAGUnlocker 'ag_dns.exe'))
)

$knownModDirs = @(
    @{ Path = $progDataBypassRu;  Tag = 'AntigravityBypassRussia';            NeedsAdmin = $true },
    @{ Path = $progDataAGUnlocker; Tag = 'AG Unlocker (ProgramData)';         NeedsAdmin = $true },
    @{ Path = $localAGUnlocker;    Tag = 'AG Unlocker (LocalAppData)';        NeedsAdmin = $false },
    @{ Path = $localBypass;        Tag = 'AntigravityBypass (LocalAppData)';  NeedsAdmin = $false },
    @{ Path = $localAgyUnlock;     Tag = 'agy-unlock (LocalAppData)';         NeedsAdmin = $false }
)

function Test-KnownHelperPath([string]$CandidatePath) {
    $norm = Normalize-FullPath $CandidatePath
    if ([string]::IsNullOrWhiteSpace($norm)) { return $false }
    foreach ($kh in $knownHelpers) {
        if ($norm.Equals($kh, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

$oldDomains = @(
    'aicode.googleapis.com', 'daily-cloudcode-pa.googleapis.com', 'cloudcode-pa.googleapis.com',
    'generativelanguage.googleapis.com', '.generativelanguage.googleapis.com',
    '.gemini.google.com', 'gemini.google.com', '.gemini.google', 'gemini.google',
    '.gemini.gstatic.com', '.bard.google.com', '.generativeai.google', '.aistudio.google.com',
    'aistudio.google.com', '.ai.studio', 'ai.studio', '.ai.google.dev', 'ai.google.dev',
    '.makersuite.google.com', 'makersuite.google.com', '.alkalicore-pa.clients6.google.com',
    '.alkalimakersuite-pa.clients6.google.com', '.webchannel-alkalimakersuite-pa.clients6.google.com',
    '.alkalimakersuite-pa.googleapis.com', '.alkalimakersuiteapplets.pa.googleapis.com',
    '.notebooklm-pa.googleapis.com', '.notebooklm.googleapis.com', '.notebooklm.google',
    '.notebooklm.google.com', '.jules.google', '.jules.google.com', '.aisandbox-pa.googleapis.com',
    '.deepmind.com', '.deepmind.google', 'deepmind.google', '.aiplatform.googleapis.com',
    '.s-aiplatform.googleapis.com'
)
$comments = @('AG_UNLOCKER_NRPT_V2', 'ANTIGRAVITY-BYPASS-RUSSIA')
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$blockPattern = '(?ms)^# BEGIN ANTIGRAVITY-BYPASS-RUSSIA\r?\n.*?^# END ANTIGRAVITY-BYPASS-RUSSIA(?:\r?\n|$)'
$items = New-Object System.Collections.ArrayList
$warnings = New-Object System.Collections.ArrayList

function Add-Candidate([string]$Kind, [string]$Id, [string]$Label, [string]$Snapshot, [bool]$NeedsAdmin) {
    [void]$items.Add([pscustomobject]@{ Kind = $Kind; Id = $Id; Label = $Label; Snapshot = $Snapshot; NeedsAdmin = $NeedsAdmin })
}

function Task-Matches($Task, [string]$Name) {
    if (!$Task -or @($Task.Actions).Count -ne 1) { return $false }
    $execPath = Normalize-FullPath ([string]$Task.Actions[0].Execute)
    if (-not (Test-KnownHelperPath $execPath)) { return $false }
    if ($Name -eq 'AG Unlocker DNS') { return ([string]$Task.Actions[0].Arguments -ceq '--dns-forwarder') }
    if ($Name -eq 'AG Unlocker Watchdog') { return ([string]$Task.Actions[0].Arguments -ceq '--watchdog') }
    return $true
}

function Rule-Snapshot($Rule) {
    return (@{
        Name = [string]$Rule.Name
        Comment = [string]$Rule.Comment
        Namespace = @($Rule.Namespace | ForEach-Object { [string]$_ })
        NameServers = @($Rule.NameServers | ForEach-Object { [string]$_ })
    } | ConvertTo-Json -Compress -Depth 5)
}

# 1. Detect active ag_dns.exe processes first so user sees running task-manager binaries immediately
try {
    $procs = Get-Win32Processes "Name = 'ag_dns.exe'"
    foreach ($process in @($procs)) {
        if (!$process) { continue }
        $procId = [string]$process.ProcessId
        if ($process.ExecutablePath) {
            $exeFull = Normalize-FullPath ([string]$process.ExecutablePath)
            if (Test-KnownHelperPath $exeFull) {
                Add-Candidate 'process' $procId "正在运行的进程 ag_dns.exe (PID $procId)：$exeFull" $exeFull $true
                [void]$warnings.Add("ag_dns.exe 进程正在运行 (PID $procId)。删除文件前请勾选它以停止该进程。")
            }
        } else {
            [void]$warnings.Add("发现 ag_dns.exe 进程 (PID $procId)，但无法获取其路径。")
            if (-not $isAdmin) {
                Add-Candidate 'process-unverified' $procId "ag_dns.exe 进程 (PID $procId) — 校验并停止" 'unverified-nonadmin' $true
            }
        }
    }
} catch { [void]$warnings.Add('无法检查正在运行的 ag_dns.exe 进程。') }

# 2. Scheduled tasks (known AG Unlocker tasks + any task executing a known ag_dns.exe helper)
if (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue) {
    $seenTasks = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($name in $oldTasks) {
        try {
            $task = Get-ScheduledTask -TaskName $name -TaskPath '\' -ErrorAction SilentlyContinue
            if (Task-Matches $task $name) {
                $xml = Export-ScheduledTask -TaskName $name -TaskPath '\' -ErrorAction Stop
                $taskKey = "\|$name"
                if ($seenTasks.Add($taskKey)) {
                    Add-Candidate 'task' $taskKey "计划任务：$name" $xml $true
                }
            }
        } catch { [void]$warnings.Add("无法检查计划任务 $name。") }
    }

    try {
        $allTasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue)
        foreach ($t in $allTasks) {
            if (!$t -or !$t.TaskName) { continue }
            $tPath = if ($t.TaskPath) { [string]$t.TaskPath } else { '\' }
            $taskKey = "$tPath|$($t.TaskName)"
            if ($seenTasks.Contains($taskKey)) { continue }
            $execMatches = $false
            foreach ($act in @($t.Actions)) {
                if ($act -and $act.Execute -and (Test-KnownHelperPath ([string]$act.Execute))) {
                    $execMatches = $true
                    break
                }
            }
            if ($execMatches) {
                try {
                    $xml = Export-ScheduledTask -TaskName $t.TaskName -TaskPath $tPath -ErrorAction Stop
                    if ($seenTasks.Add($taskKey)) {
                        Add-Candidate 'task' $taskKey "计划任务：$tPath$($t.TaskName)" $xml $true
                    }
                } catch {}
            }
        }
    } catch {}
} else { [void]$warnings.Add('无法检查计划任务。') }

# 3. Windows Services pointing strictly to known ag_dns.exe paths
try {
    $svcs = if (Get-Command Get-CimInstance -ErrorAction SilentlyContinue) {
        Get-CimInstance Win32_Service -ErrorAction SilentlyContinue
    } else {
        Get-WmiObject Win32_Service -ErrorAction SilentlyContinue
    }
    foreach ($svc in @($svcs)) {
        if (!$svc -or -not ($svc.PSObject.Properties['PathName']) -or [string]::IsNullOrWhiteSpace($svc.PathName)) { continue }
        $svcPath = Normalize-FullPath ([string]$svc.PathName)
        if (Test-KnownHelperPath $svcPath) {
            $svcSnap = (@{ Name = [string]$svc.Name; DisplayName = [string]$svc.DisplayName; PathName = [string]$svc.PathName; StartMode = [string]$svc.StartMode } | ConvertTo-Json -Compress)
            Add-Candidate 'service' ([string]$svc.Name) "Windows 服务：$($svc.Name) ($svcPath)" $svcSnap $true
        }
    }
} catch {}

# 4. Known NRPT DNS rules
if (Get-Command Get-DnsClientNrptRule -ErrorAction SilentlyContinue) {
    try {
        foreach ($rule in @(Get-DnsClientNrptRule -ErrorAction Stop)) {
            $domains = @($rule.Namespace | ForEach-Object { [string]$_ })
            if ($rule.Comment -in $comments -and $domains.Count -eq 1 -and $domains[0] -in $oldDomains) {
                $label = "NRPT DNS 规则：$($domains[0]) ($($rule.Comment))"
                Add-Candidate 'nrpt' ([string]$rule.Name) $label (Rule-Snapshot $rule) $true
            }
        }
    } catch { [void]$warnings.Add('无法检查 DNS 规则。请以管理员身份运行检查。') }
} else { [void]$warnings.Add('无法检查 DNS 规则。') }

# 5. Proxy environment variables
foreach ($scopeInfo in @(
    @{ Scope = 'User'; Kind = 'env'; NeedsAdmin = $false; Prefix = '用户环境变量' },
    @{ Scope = 'Machine'; Kind = 'env-machine'; NeedsAdmin = $true; Prefix = '系统环境变量' }
)) {
    try {
        $envValue = [Environment]::GetEnvironmentVariable('AG_LS_PROXY', $scopeInfo.Scope)
        if ($envValue -ceq 'http://127.0.0.1:53129') {
            Add-Candidate $scopeInfo.Kind 'AG_LS_PROXY' "$($scopeInfo.Prefix) AG_LS_PROXY (127.0.0.1:53129)" $envValue $scopeInfo.NeedsAdmin
        }
    } catch { [void]$warnings.Add("无法检查环境变量 AG_LS_PROXY ($($scopeInfo.Scope))。") }
}

# 6. Marked ANTIGRAVITY-BYPASS-RUSSIA hosts block
try {
    if (Test-Path -LiteralPath $hosts -PathType Leaf) {
        $bytes = [IO.File]::ReadAllBytes($hosts)
        $text = [Text.Encoding]::GetEncoding(28591).GetString($bytes)
        $matches = [regex]::Matches($text, $blockPattern)
        if ($matches.Count -eq 1) {
            Add-Candidate 'hosts' 'hosts' 'hosts 中标记的 ANTIGRAVITY-BYPASS-RUSSIA 区块' (Get-FileSha256 $hosts) $true
        } elseif ($matches.Count -gt 1) {
            [void]$warnings.Add('hosts 中发现多个 ANTIGRAVITY-BYPASS-RUSSIA 区块，已禁用自动修改。')
        }
    }
} catch { [void]$warnings.Add('无法检查 hosts 文件。') }

# 7. Dedicated legacy mod directories (AntigravityBypassRussia, AGUnlocker, AntigravityBypass, agy-unlock)
foreach ($entry in $knownModDirs) {
    $dirPath = $entry.Path
    if (-not (Test-Path -LiteralPath $dirPath -PathType Container)) { continue }
    if (Test-IsReparsePoint $dirPath) {
        [void]$warnings.Add("文件夹 $dirPath 是链接，出于安全考虑已跳过。")
        continue
    }
    try {
        $snap = Get-DirSnapshot $dirPath
        $hasDnsExe = Test-Path -LiteralPath (Join-Path $dirPath 'ag_dns.exe') -PathType Leaf
        $fileCount = @($snap.Split('|')[0])[0]
        $detail = if ($hasDnsExe) { "含 ag_dns.exe，共 $fileCount 个文件" } else { "共 $fileCount 个文件" }
        Add-Candidate 'dir' $dirPath "文件夹 $($entry.Tag)（$detail）：$dirPath" $snap ([bool]$entry.NeedsAdmin)
    } catch {
        [void]$warnings.Add("文件夹 $dirPath 未做修改，请手动检查。")
    }
}

# 8. Detect explicit markers of third-party patchers safely (never delete unknown tools)
try {
    $regionFixBin = Join-Path $env:LOCALAPPDATA 'Programs\AntigravityRegionFix\bin'
    if (Test-Path -LiteralPath $regionFixBin -PathType Container) {
        foreach ($scriptFile in @(Get-ChildItem -LiteralPath $regionFixBin -File -ErrorAction SilentlyContinue)) {
            if ($scriptFile.Length -le 65536) {
                $content = [IO.File]::ReadAllText($scriptFile.FullName, [Text.Encoding]::UTF8)
                if ($content -match '# antigravity-region-fix launcher') {
                    [void]$warnings.Add("检测到第三方加载器 antigravity-region-fix：$($scriptFile.FullName)。它不会被自动删除。")
                    break
                }
            }
        }
    }
} catch {}

if (-not [string]::IsNullOrWhiteSpace($AppPath)) {
    try {
        $srvDir = Join-Path $AppPath 'resources\bin'
        if (Test-Path -LiteralPath $srvDir -PathType Container) {
            $sidecars = @('language_server.exe.agybak', 'language_server.exe.pagy.json') | Where-Object { Test-Path -LiteralPath (Join-Path $srvDir $_) -PathType Leaf }
            if ($sidecars.Count -gt 0) {
                [void]$warnings.Add('检测到 language_server.exe 旁有第三方补丁文件（' + ($sidecars -join ', ') + '). 如果主文件已被修改，请先用原补丁工具恢复原版。')
            }
        }
    } catch {}
}

if ($ReadOnly) {
    [pscustomobject]@{
        Administrator = $isAdmin
        Candidates = @($items | ForEach-Object { [pscustomobject]@{ Type = $_.Kind; Id = $_.Id; Label = $_.Label; NeedsAdmin = $_.NeedsAdmin } })
        Warnings = @($warnings)
    } | ConvertTo-Json -Depth 6
    return
}

$form = New-Object System.Windows.Forms.Form
$form.Text = '检查并清理旧 mod 和 Antigravity DNS 补丁'
$form.StartPosition = 'CenterScreen'
$form.Size = New-Object System.Drawing.Size(780, 560)
$form.MinimumSize = New-Object System.Drawing.Size(780, 560)
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)

$note = New-Object System.Windows.Forms.Label
$note.Location = New-Object System.Drawing.Point(15, 14)
$note.Size = New-Object System.Drawing.Size(735, 62)
$note.Anchor = 'Top,Left,Right'
$note.Text = "请只勾选你确定要删除的、已识别的 Antigravity 旧补丁残留。`r`n不会改动 VPN 客户端和未知的系统设置。删除前会自动创建备份。"
$form.Controls.Add($note)

$list = New-Object System.Windows.Forms.CheckedListBox
$list.Location = New-Object System.Drawing.Point(15, 82)
$list.Size = New-Object System.Drawing.Size(735, 290)
$list.Anchor = 'Top,Bottom,Left,Right'
$list.CheckOnClick = $true
$list.HorizontalScrollbar = $true
foreach ($item in $items) {
    $suffix = if ($item.NeedsAdmin -and !$isAdmin) { ' [需要管理员权限]' } else { '' }
    $checked = ($AutoSelect -and $item.Kind -ne 'process-unverified' -and ($isAdmin -or -not $item.NeedsAdmin))
    [void]$list.Items.Add(($item.Label + $suffix), $checked)
}
$form.Controls.Add($list)

$status = New-Object System.Windows.Forms.Label
$status.Location = New-Object System.Drawing.Point(15, 382)
$status.Size = New-Object System.Drawing.Size(735, 58)
$status.Anchor = 'Bottom,Left,Right'
$status.Text = if ($items.Count -eq 0) {
    '未发现已知的旧 mod 和 DNS 补丁残留。'
} elseif ($AutoSelect) {
    "发现 $($items.Count) 个组件。已识别且可操作的项已勾选——请检查列表并确认删除。"
} else {
    "发现 $($items.Count) 个组件。默认不勾选任何项。"
}
if ($warnings.Count) { $status.Text += ' ' + ($warnings -join ' ') }
$form.Controls.Add($status)

$apply = New-Object System.Windows.Forms.Button
$apply.Location = New-Object System.Drawing.Point(15, 456)
$apply.Size = New-Object System.Drawing.Size(185, 38)
$apply.Anchor = 'Bottom,Left'
$apply.Text = '删除所选'
$form.Controls.Add($apply)

$selectAllBtn = New-Object System.Windows.Forms.Button
$selectAllBtn.Location = New-Object System.Drawing.Point(210, 456)
$selectAllBtn.Size = New-Object System.Drawing.Size(155, 38)
$selectAllBtn.Anchor = 'Bottom,Left'
$selectAllBtn.Text = '全选可用项'
$selectAllBtn.Enabled = ($items.Count -gt 0)
$selectAllBtn.Add_Click({
    for ($i = 0; $i -lt $items.Count; $i++) {
        $it = $items[$i]
        if ($it.Kind -ne 'process-unverified' -and ($isAdmin -or -not $it.NeedsAdmin)) {
            $list.SetItemChecked($i, $true)
        }
    }
})
$form.Controls.Add($selectAllBtn)

$cancel = New-Object System.Windows.Forms.Button
$cancel.Location = New-Object System.Drawing.Point(375, 456)
$cancel.Size = New-Object System.Drawing.Size(120, 38)
$cancel.Anchor = 'Bottom,Left'
$cancel.Text = '关闭'
$cancel.Add_Click({ $form.Close() })
$form.Controls.Add($cancel)

if (-not $isAdmin -and @($items | Where-Object { $_.NeedsAdmin }).Count -gt 0) {
    $elevate = New-Object System.Windows.Forms.Button
    $elevate.Location = New-Object System.Drawing.Point(505, 456)
    $elevate.Size = New-Object System.Drawing.Size(245, 38)
    $elevate.Anchor = 'Bottom,Left'
    $elevate.Text = '以管理员身份重启'
    $elevate.Add_Click({
        try {
            $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
            if ($AutoSelect) { $argList += '-AutoSelect' }
            if (-not [string]::IsNullOrWhiteSpace($AppPath)) { $argList += @('-AppPath', "`"$AppPath`"") }
            Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs
            $form.Close()
        } catch {}
    })
    $form.Controls.Add($elevate)
}

function Get-KindPriority([string]$Kind) {
    switch ($Kind) {
        'process' { return 1 }
        'service' { return 2 }
        'task'    { return 3 }
        'dir'     { return 4 }
        'file'    { return 4 }
        'nrpt'    { return 5 }
        'hosts'   { return 6 }
        default   { return 7 }
    }
}

$apply.Add_Click({
    try {
        $selected = @($list.CheckedIndices | ForEach-Object { $items[[int]$_] } | Sort-Object { Get-KindPriority $_.Kind })
        if (!$selected.Count) { throw '请先勾选需要的组件。' }
        if (@($selected | Where-Object { $_.Kind -eq 'process-unverified' }).Count -gt 0 -or
            (!$isAdmin -and @($selected | Where-Object NeedsAdmin).Count -gt 0)) {
            throw '要检查正在运行的 ag_dns.exe 路径并删除系统组件，请点击「以管理员身份重启」。'
        }

        $description = ($selected | ForEach-Object { '• ' + $_.Label }) -join [Environment]::NewLine
        $message = "确认删除所选的 Antigravity 旧组件。`r`n停止 ag_dns.exe 并删除规则可能会改变 Antigravity 域名的网络路由。删除前会自动创建备份。`r`n`r`n$description"
        if ([System.Windows.Forms.MessageBox]::Show($form, $message, '确认删除', 'YesNo', 'Warning') -ne [System.Windows.Forms.DialogResult]::Yes) { return }

        $apply.Enabled = $false
        $selectAllBtn.Enabled = $false
        $form.UseWaitCursor = $true
        $backupDir = Join-Path $env:LOCALAPPDATA ('Antigravity-RU-Patcher\conflicts-backup\' + [DateTime]::Now.ToString('yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N'))
        New-Item -Path $backupDir -ItemType Directory -Force | Out-Null

        $removed = New-Object System.Collections.ArrayList
        $errors = New-Object System.Collections.ArrayList
        $flushDns = $false
        $counter = 0

        foreach ($item in $selected) {
            $counter++
            try {
                switch ($item.Kind) {
                    'process' {
                        $pidInt = [int]$item.Id
                        $live = @(Get-Win32Processes "ProcessId = $pidInt") | Select-Object -First 1
                        if (-not $live) {
                            # Process already exited before deletion
                            break
                        }
                        $liveExe = Normalize-FullPath ([string]$live.ExecutablePath)
                        if ([string]::IsNullOrWhiteSpace($liveExe) -or -not ($liveExe.Equals($item.Snapshot, [StringComparison]::OrdinalIgnoreCase)) -or -not (Test-KnownHelperPath $liveExe)) {
                            throw '进程路径已变化或不属于已知的 Antigravity mod。'
                        }
                        @{ ProcessId = $pidInt; ExecutablePath = $liveExe; CommandLine = [string]$live.CommandLine } | Export-Clixml -LiteralPath (Join-Path $backupDir ("process-{0}.clixml" -f $counter)) -ErrorAction Stop
                        Stop-Process -Id $pidInt -Force -ErrorAction Stop
                        for ($w = 0; $w -lt 30; $w++) {
                            if (-not (Get-Process -Id $pidInt -ErrorAction SilentlyContinue)) { break }
                            Start-Sleep -Milliseconds 100
                        }
                        if (Get-Process -Id $pidInt -ErrorAction SilentlyContinue) {
                            throw "ag_dns.exe 进程 (PID $pidInt) 未及时退出。"
                        }
                    }
                    'service' {
                        $svcs = if (Get-Command Get-CimInstance -ErrorAction SilentlyContinue) {
                            Get-CimInstance Win32_Service -Filter ("Name = '" + $item.Id.Replace("'", "''") + "'") -ErrorAction Stop
                        } else {
                            Get-WmiObject Win32_Service -Filter ("Name = '" + $item.Id.Replace("'", "''") + "'") -ErrorAction Stop
                        }
                        $currentSvc = @($svcs) | Select-Object -First 1
                        if (!$currentSvc -or -not (Test-KnownHelperPath ([string]$currentSvc.PathName))) {
                            throw '服务参数在检查后发生了变化。'
                        }
                        $currentSvc | Export-Clixml -LiteralPath (Join-Path $backupDir ("service-{0}.clixml" -f $counter)) -Depth 4 -ErrorAction Stop
                        if ([string]$currentSvc.State -eq 'Running') {
                            Stop-Service -Name $item.Id -Force -ErrorAction SilentlyContinue
                            Start-Sleep -Milliseconds 500
                        }
                        $scOut = & sc.exe delete $item.Id 2>&1
                        if ($LASTEXITCODE -ne 0) {
                            throw ("无法删除服务：" + ($scOut | Out-String).Trim())
                        }
                    }
                    'task' {
                        $parts = $item.Id.Split('|', 2)
                        $tPath = if ($parts.Count -eq 2 -and -not [string]::IsNullOrWhiteSpace($parts[0])) { $parts[0] } else { '\' }
                        $tName = if ($parts.Count -eq 2) { $parts[1] } else { $item.Id }
                        $current = Get-ScheduledTask -TaskName $tName -TaskPath $tPath -ErrorAction Stop
                        $validExec = $false
                        foreach ($act in @($current.Actions)) {
                            if ($act -and $act.Execute -and (Test-KnownHelperPath ([string]$act.Execute))) { $validExec = $true; break }
                        }
                        if (-not $validExec) { throw '计划任务操作在检查后发生了变化。' }
                        $xml = Export-ScheduledTask -TaskName $tName -TaskPath $tPath -ErrorAction Stop
                        if ($xml -cne $item.Snapshot) { throw '计划任务在检查后发生了变化。' }
                        [IO.File]::WriteAllText((Join-Path $backupDir ("task-{0}.xml" -f $counter)), $xml, (New-Object Text.UTF8Encoding($true)))
                        Unregister-ScheduledTask -TaskName $tName -TaskPath $tPath -Confirm:$false -ErrorAction Stop
                    }
                    'nrpt' {
                        $current = Get-DnsClientNrptRule -Name $item.Id -ErrorAction Stop
                        if ((Rule-Snapshot $current) -cne $item.Snapshot) { throw 'DNS 规则在检查后发生了变化。' }
                        $current | Export-Clixml -LiteralPath (Join-Path $backupDir ("nrpt-{0}.clixml" -f $counter)) -Depth 8 -ErrorAction Stop
                        Remove-DnsClientNrptRule -Name $item.Id -Force -ErrorAction Stop
                        $flushDns = $true
                    }
                    'env' {
                        $current = [Environment]::GetEnvironmentVariable($item.Id, 'User')
                        if ($current -cne $item.Snapshot) { throw '环境变量值在检查后发生了变化。' }
                        @{ Scope = 'User'; Name = $item.Id; Value = $current } | Export-Clixml -LiteralPath (Join-Path $backupDir ("env-{0}.clixml" -f $counter)) -ErrorAction Stop
                        [Environment]::SetEnvironmentVariable($item.Id, $null, 'User')
                    }
                    'env-machine' {
                        $current = [Environment]::GetEnvironmentVariable($item.Id, 'Machine')
                        if ($current -cne $item.Snapshot) { throw '环境变量值在检查后发生了变化。' }
                        @{ Scope = 'Machine'; Name = $item.Id; Value = $current } | Export-Clixml -LiteralPath (Join-Path $backupDir ("env-machine-{0}.clixml" -f $counter)) -ErrorAction Stop
                        [Environment]::SetEnvironmentVariable($item.Id, $null, 'Machine')
                    }
                    'hosts' {
                        if ((Get-FileSha256 $hosts) -cne $item.Snapshot) { throw 'hosts 文件在检查后发生了变化。' }
                        Copy-Item -LiteralPath $hosts -Destination (Join-Path $backupDir 'hosts.original') -ErrorAction Stop
                        $bytes = [IO.File]::ReadAllBytes($hosts)
                        $encoding = [Text.Encoding]::GetEncoding(28591)
                        $text = $encoding.GetString($bytes)
                        if ([regex]::Matches($text, $blockPattern).Count -ne 1) { throw 'hosts 区块内容已变化。' }
                        $edited = (New-Object regex($blockPattern)).Replace($text, '', 1)
                        $temp = Join-Path (Split-Path -Parent $hosts) ('.antigravity-hosts-' + [guid]::NewGuid().ToString('N') + '.tmp')
                        try {
                            [IO.File]::WriteAllBytes($temp, $encoding.GetBytes($edited))
                            if ((Get-FileSha256 $hosts) -cne $item.Snapshot) { throw 'hosts 文件在准备过程中发生了变化。' }
                            [IO.File]::Replace($temp, $hosts, [NullString]::Value)
                        } finally {
                            if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
                        }
                        $flushDns = $true
                    }
                    'dir' {
                        if (Test-IsReparsePoint $item.Id) { throw '该文件夹是链接，已取消删除。' }
                        $dirNorm = Normalize-FullPath $item.Id
                        $prefix = $dirNorm + '\'
                        $hasExeInDir = Test-Path -LiteralPath (Join-Path $dirNorm 'ag_dns.exe') -PathType Leaf
                        $locking = @(Get-Win32Processes "Name = 'ag_dns.exe'" | Where-Object {
                            if ($_.ExecutablePath) {
                                $ep = Normalize-FullPath ([string]$_.ExecutablePath)
                                return $ep.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
                            }
                            return $hasExeInDir
                        })
                        if ($locking.Count -gt 0) {
                            throw 'ag_dns.exe 进程仍从该文件夹运行。请勾选该进程以停止并重试。'
                        }
                        if ((Get-DirSnapshot $item.Id) -cne $item.Snapshot) { throw '文件夹内容在检查后发生了变化。' }
                        $leaf = Split-Path -Leaf $item.Id
                        $dirBackup = Join-Path $backupDir ("dir-{0}-{1}" -f $counter, $leaf)
                        Copy-Item -LiteralPath $item.Id -Destination $dirBackup -Recurse -Force -ErrorAction Stop
                        Remove-Item -LiteralPath $item.Id -Recurse -Force -ErrorAction Stop
                    }
                    'file' {
                        $runningHelper = @(Get-Win32Processes "Name = 'ag_dns.exe'" | Where-Object {
                            $_.ExecutablePath -and ((Normalize-FullPath ([string]$_.ExecutablePath)) -ieq $item.Id)
                        })
                        if ($runningHelper.Count -gt 0) {
                            throw 'ag_dns.exe 进程当前正在运行，请先停止该进程。'
                        }
                        if ((Get-FileSha256 $item.Id) -cne $item.Snapshot) { throw '文件在检查后发生了变化。' }
                        Copy-Item -LiteralPath $item.Id -Destination (Join-Path $backupDir 'ag_dns.exe.backup') -ErrorAction Stop
                        Remove-Item -LiteralPath $item.Id -Force -ErrorAction Stop
                    }
                }
                [void]$removed.Add($item.Label)
            } catch {
                [void]$errors.Add(($item.Label + ': ' + $_.Exception.Message))
            }
        }

        if ($flushDns) {
            try {
                if (Get-Command Clear-DnsClientCache -ErrorAction SilentlyContinue) { Clear-DnsClientCache -ErrorAction SilentlyContinue }
                else { & ipconfig /flushdns | Out-Null }
            } catch {}
        }

        $readmeRestore = @(
            '已删除的 Antigravity 组件备份',
            ('日期：' + (Get-Date).ToString('o')),
            '',
            '此文件夹中的文件：',
            '- hosts.original -> %SystemRoot%\System32\drivers\etc\hosts 的原始副本',
            '- process-*.clixml -> 已停止的 ag_dns.exe 进程信息',
            '- service-*.clixml -> 已删除的 Windows 服务信息',
            '- task-*.xml -> 计划任务导出 (Register-ScheduledTask)',
            '- nrpt-*.clixml -> NRPT DNS 规则参数 (Import-Clixml)',
            '- env-*.clixml -> AG_LS_PROXY 环境变量值',
            '- dir-* -> 已删除的 mod 文件夹完整副本 (AntigravityBypassRussia / AGUnlocker / AntigravityBypass / agy-unlock)'
        ) -join "`r`n"
        [IO.File]::WriteAllText((Join-Path $backupDir 'README-RESTORE.txt'), $readmeRestore, (New-Object Text.UTF8Encoding($true)))
        @{ Removed = @($removed); Errors = @($errors); Created = (Get-Date).ToString('o') } | Export-Clixml -LiteralPath (Join-Path $backupDir 'result.clixml') -Depth 5

        $resultMsg = "已删除：$($removed.Count) 项。错误：$($errors.Count) 项。`r`n备份已保存到：$backupDir"
        if ($errors.Count) { $resultMsg += "`r`n`r`n" + ($errors -join "`r`n") }
        [void][System.Windows.Forms.MessageBox]::Show($form, $resultMsg, '结果', 'OK', 'Information')
        $form.Close()
    } catch {
        [void][System.Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, '未执行更改', 'OK', 'Warning')
    } finally {
        $form.UseWaitCursor = $false
        $apply.Enabled = $true
        $selectAllBtn.Enabled = ($items.Count -gt 0)
    }
})

[void]$form.ShowDialog()
