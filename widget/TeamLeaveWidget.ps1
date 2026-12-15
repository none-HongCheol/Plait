# TeamLeaveWidget-Package (이 줄은 자동 업데이트 확인용이니 지우지 마세요)
# TeamCal 2.1.3 — Plait으로 옮기기 전용
#  - 사내용 TeamCal은 Plait으로 합쳐졌다. 이 버전은 Plait 설치 파일을 받아 확인한 뒤 조용히 설치하고 TeamCal을 정리한다.
#  - 팀 휴가 사이트 주소는 이 파일에 없다. 업데이트 때 남은 예전 파일(TeamLeaveWidget.ps1.bak)에서 읽어 Plait에 넘긴다.
#  - 실패하고 [나중에]를 누르면 예전 TeamCal(.bak)로 되돌린다. 다음 업데이트 알림 때 다시 시도한다.
param([switch]$Setup, [switch]$Uninstall)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, System.Net.Http

$AppName    = 'TeamCal'
$AppVersion = '2.1.3'
$AppDir     = Join-Path $env:LOCALAPPDATA 'TeamLeaveWidget'
$Installed  = Join-Path $AppDir 'TeamLeaveWidget.ps1'
$Backup     = "$Installed.bak"
$Launcher   = Join-Path $AppDir 'launch.vbs'
$UninstKey  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\TeamCal'
$PlaitDir   = Join-Path $env:LOCALAPPDATA 'TeamCalExternal'
$PlaitVer   = 'https://none-hongcheol.github.io/Plait/external/version.json'
$OldNames   = @('TeamCal', '팀 휴가 위젯')
$Utf8       = New-Object System.Text.UTF8Encoding($false)

function Write-Log($text) {
    try { Add-Content -LiteralPath (Join-Path $AppDir 'error.log') -Value "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] migrate: $text" -Encoding UTF8 } catch { }
}

# 같은 스크립트가 두 번 뜨지 않게
$mutex = New-Object System.Threading.Mutex($false, 'Local\TeamLeaveWidgetMigrate')
if (-not $mutex.WaitOne(0)) { return }

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[System.Windows.Forms.Application]::EnableVisualStyles()

# ---------------- 화면 ----------------
$C_BG = [Drawing.Color]::FromArgb(251, 250, 247); $C_FG = [Drawing.Color]::FromArgb(27, 27, 29); $C_MUTED = [Drawing.Color]::FromArgb(107, 107, 112)
$C_LINE = [Drawing.Color]::FromArgb(235, 232, 225); $C_ACC = [Drawing.Color]::FromArgb(224, 89, 42); $C_OK = [Drawing.Color]::FromArgb(23, 138, 107)
$C_ERR = [Drawing.Color]::FromArgb(194, 59, 47); $C_WAIT = [Drawing.Color]::FromArgb(176, 172, 163)
$F = 'Malgun Gothic'

$form = New-Object System.Windows.Forms.Form
$form.Text = $AppName; $form.FormBorderStyle = 'FixedSingle'; $form.MaximizeBox = $false; $form.MinimizeBox = $false
$form.StartPosition = 'CenterScreen'; $form.BackColor = $C_BG; $form.AutoScaleMode = 'Dpi'
$form.ClientSize = New-Object Drawing.Size(320, 214); $form.TopMost = $true

function New-Label($text, $y, $size, $style, $color) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.AutoSize = $false; $l.Location = New-Object Drawing.Point(20, $y); $l.Size = New-Object Drawing.Size(285, ([int]($size * 2.2)))
    $l.Font = New-Object Drawing.Font($F, $size, $style); $l.ForeColor = $color; $l.BackColor = $C_BG
    $form.Controls.Add($l); $l
}
$lTitle = New-Label 'TeamCal이 Plait으로 바뀌어요' 16 11 ([Drawing.FontStyle]::Bold) $C_FG
$lSub   = New-Label '팀 휴가 사이트 연결은 그대로 넘어가요' 42 9 ([Drawing.FontStyle]::Regular) $C_MUTED
$steps  = @(
    (New-Label '○  설치 파일 받기' 74 9.5 ([Drawing.FontStyle]::Regular) $C_WAIT),
    (New-Label '○  Plait 설치' 98 9.5 ([Drawing.FontStyle]::Regular) $C_WAIT),
    (New-Label '○  TeamCal 정리' 122 9.5 ([Drawing.FontStyle]::Regular) $C_WAIT)
)
$stepNames = @('설치 파일 받기', 'Plait 설치', 'TeamCal 정리')
$bar = New-Object System.Windows.Forms.ProgressBar
$bar.Location = New-Object Drawing.Point(20, 156); $bar.Size = New-Object Drawing.Size(280, 6); $bar.Style = 'Marquee'; $bar.MarqueeAnimationSpeed = 30
$form.Controls.Add($bar)
function New-Btn($text, $x, $primary) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text; $b.Location = New-Object Drawing.Point($x, 170); $b.Size = New-Object Drawing.Size(86, 30)
    $b.FlatStyle = 'Flat'; $b.Font = New-Object Drawing.Font($F, 9); $b.Visible = $false
    if ($primary) { $b.BackColor = $C_ACC; $b.ForeColor = [Drawing.Color]::White; $b.FlatAppearance.BorderColor = $C_ACC }
    else { $b.BackColor = [Drawing.Color]::White; $b.ForeColor = $C_FG; $b.FlatAppearance.BorderColor = $C_LINE }
    $form.Controls.Add($b); $b
}
$bLater = New-Btn '나중에' 122 $false
$bRetry = New-Btn '다시 시도' 214 $true

function Set-Step([int]$i, [string]$state, [string]$extra) {
    $mark = @{ wait = '○'; now = '●'; done = '✓'; bad = '✕' }[$state]
    $col  = @{ wait = $C_WAIT; now = $C_ACC; done = $C_OK; bad = $C_ERR }[$state]
    $steps[$i].Text = "$mark  $($stepNames[$i])$(if ($extra) { " · $extra" })"; $steps[$i].ForeColor = $col
}

# ---------------- 단계 ----------------
$script:st = @{ Phase = 'idle'; Task = $null; Proc = $null; Info = $null; Tmp = $null; At = [DateTime]::UtcNow }
$http = New-Object System.Net.Http.HttpClient
$http.Timeout = [TimeSpan]::FromMinutes(5)

function Get-SiteUrl {   # 업데이트 때 남은 예전 TeamCal 파일에서 팀 휴가 사이트 주소를 읽는다 (이 파일에는 넣지 않는다)
    try {
        if (Test-Path -LiteralPath $Backup) {
            $t = [IO.File]::ReadAllText($Backup, $Utf8)
            $m = [regex]::Match($t, '(?m)^\$SiteUrl\s*=\s*''([^'']+)''')
            if ($m.Success) { return $m.Groups[1].Value }
        }
    } catch { Write-Log "site: $($_.Exception.Message)" }
    return $null
}

function Show-Fail([string]$where, [string]$why) {
    $script:st.Phase = 'fail'
    $bar.Visible = $false
    $lTitle.Text = 'Plait을 설치하지 못했어요'
    $lSub.Text = if (Test-Path -LiteralPath $Backup) { '인터넷 연결 확인 · TeamCal은 그대로 써요' } else { '인터넷 연결 확인 후 다시 시도' }
    $idx = [array]::IndexOf($stepNames, $where); if ($idx -ge 0) { Set-Step $idx 'bad' $why }
    $bLater.Visible = $true; $bRetry.Visible = $true
    Write-Log "$where · $why"
}

function Start-Migrate {
    $bLater.Visible = $false; $bRetry.Visible = $false; $bar.Visible = $true
    $lTitle.Text = 'TeamCal이 Plait으로 바뀌어요'; $lSub.Text = '팀 휴가 사이트 연결은 그대로 넘어가요'
    for ($i = 0; $i -lt 3; $i++) { Set-Step $i 'wait' '' }
    Set-Step 0 'now' ''
    $script:st.Phase = 'ver'
    $script:st.Task = $http.GetStringAsync($PlaitVer + '?t=' + [DateTime]::UtcNow.Ticks)
}

function Remove-TeamCal {   # 바로가기·자동 실행·제어판 등록을 지우고, 프로그램 폴더는 이 창이 닫힌 뒤 지운다
    $links = @()
    foreach ($n in $OldNames) {
        foreach ($dir in @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))) { $links += (Join-Path $dir "$n.lnk") }
    }
    foreach ($l in $links) { Remove-Item -LiteralPath $l -Force -ErrorAction SilentlyContinue }
    Remove-Item -Path $UninstKey -Recurse -Force -ErrorAction SilentlyContinue
    $cmd = Join-Path $env:TEMP 'TeamCal_cleanup.cmd'
    $body = "@echo off`r`nchcp 65001 >nul`r`ntimeout /t 3 /nobreak >nul`r`n" +
            "for /l %%i in (1,1,15) do (`r`n  if exist `"$AppDir`" ( rmdir /s /q `"$AppDir`" 2>nul & timeout /t 2 /nobreak >nul )`r`n)`r`n" +
            "del `"%~f0`"`r`n"
    [IO.File]::WriteAllText($cmd, $body, $Utf8)
    Start-Process "$env:SystemRoot\System32\cmd.exe" -ArgumentList "/c `"$cmd`"" -WindowStyle Hidden
}

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 200
$timer.Add_Tick({
    $s = $script:st
    try {
        switch ($s.Phase) {
            'ver' {
                if (-not $s.Task.IsCompleted) { return }
                if ($s.Task.IsFaulted -or $s.Task.IsCanceled) { Show-Fail '설치 파일 받기' '연결 오류'; return }
                $j = $s.Task.Result | ConvertFrom-Json
                if (-not $j.setup -or -not $j.sha256 -or $j.setup -notmatch '^https://github\.com/none-HongCheol/Plait/releases/download/') { Show-Fail '설치 파일 받기' '정보 없음'; return }
                $s.Info = $j; $s.Phase = 'dl'
                $s.Task = $http.GetByteArrayAsync([string]$j.setup)
            }
            'dl' {
                if (-not $s.Task.IsCompleted) { return }
                if ($s.Task.IsFaulted -or $s.Task.IsCanceled) { Show-Fail '설치 파일 받기' '연결 오류'; return }
                $bytes = $s.Task.Result
                $sha = [Security.Cryptography.SHA256]::Create()
                $hex = -join ($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString('X2') })
                if ($hex -ne ([string]$s.Info.sha256).ToUpper()) { Show-Fail '설치 파일 받기' '파일 확인 실패'; return }
                $s.Tmp = Join-Path $env:TEMP ("Plait_setup_" + [Guid]::NewGuid().ToString('N').Substring(0, 8) + ".exe")
                [IO.File]::WriteAllBytes($s.Tmp, $bytes)
                $site = Get-SiteUrl   # Plait이 처음 켜질 때 읽어 간다 (handoff.json, 읽으면 지움)
                if ($site) {
                    New-Item -ItemType Directory -Force -Path $PlaitDir | Out-Null
                    [IO.File]::WriteAllText((Join-Path $PlaitDir 'handoff.json'), (@{ site = $site; from = 'TeamCal ' + $AppVersion } | ConvertTo-Json -Compress), $Utf8)
                }
                Set-Step 0 'done' ''; Set-Step 1 'now' ''
                $s.Proc = Start-Process $s.Tmp -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-' -PassThru
                $s.Phase = 'inst'; $s.At = [DateTime]::UtcNow
            }
            'inst' {
                if (-not $s.Proc.HasExited) {
                    if (([DateTime]::UtcNow - $s.At).TotalMinutes -gt 10) { Show-Fail 'Plait 설치' '시간 초과' }
                    return
                }
                Remove-Item -LiteralPath $s.Tmp -Force -ErrorAction SilentlyContinue
                if ($s.Proc.ExitCode -ne 0) { Show-Fail 'Plait 설치' "설치 오류 $($s.Proc.ExitCode)"; return }
                Set-Step 1 'done' ''; Set-Step 2 'now' ''
                $s.Phase = 'clean'
            }
            'clean' {
                $s.Phase = 'end'
                Remove-TeamCal
                Set-Step 2 'done' ''
                $bar.Style = 'Continuous'; $bar.Value = 100
                $lTitle.Text = 'Plait으로 옮겼어요'; $lSub.Text = 'Plait에서 계정을 만들고 팀 휴가에 로그인'
                $s.At = [DateTime]::UtcNow
            }
            'end' {
                if (([DateTime]::UtcNow - $s.At).TotalSeconds -ge 2.5) { $s.Phase = 'closed'; $form.Close() }
            }
        }
    } catch {
        Write-Log "tick $($s.Phase): $($_.Exception.Message)"
        Show-Fail $(if ($s.Phase -eq 'inst') { 'Plait 설치' } elseif ($s.Phase -eq 'clean') { 'TeamCal 정리' } else { '설치 파일 받기' }) '오류'
    }
})

$bRetry.Add_Click({ Start-Migrate })
$bLater.Add_Click({
    # 예전 TeamCal로 되돌리고 다시 켠다 (다음 업데이트 알림 때 다시 시도)
    try {
        if (Test-Path -LiteralPath $Backup) {
            Copy-Item -LiteralPath $Backup -Destination $Installed -Force
            Remove-Item -LiteralPath (Join-Path $PlaitDir 'handoff.json') -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $Launcher) { Start-Process "$env:SystemRoot\System32\wscript.exe" -ArgumentList "`"$Launcher`"" }
        }
    } catch { Write-Log "later: $($_.Exception.Message)" }
    $script:st.Phase = 'closed'; $form.Close()
})
$form.Add_FormClosing({
    param($sender, $e)
    if ($script:st.Phase -in @('ver', 'dl', 'inst', 'clean')) { $e.Cancel = $true }   # 설치하는 중에는 닫지 않는다
})
$form.Add_Shown({ Start-Migrate; $timer.Start() })
[void]$form.ShowDialog()
$timer.Stop(); $http.Dispose()
try { $mutex.ReleaseMutex() } catch { }
