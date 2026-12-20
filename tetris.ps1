# ==============================================================================
# POWERSHELL TETRIS: ARCADE EDITION
# Pure PowerShell (Compatible with Windows PowerShell 5.1 & PowerShell 7+)
# Note: Run in Windows Terminal, PowerShell, or pwsh (Not PowerShell ISE)
# ==============================================================================

$ErrorActionPreference = 'Stop'

if ([Console]::WindowWidth -lt 76 -or [Console]::WindowHeight -lt 25) {
    Write-Host "Please resize your terminal window to at least 76x25 (current: $([Console]::WindowWidth)x$([Console]::WindowHeight)) and try again." -ForegroundColor Yellow
    return
}

# --- Paths & Persistence ---
$script:SaveDir      = Join-Path $HOME ".ps-tetris"
$script:SettingsPath = Join-Path $script:SaveDir "settings.json"
$script:ScoresPath   = Join-Path $script:SaveDir "highscores.json"

$script:DefaultSettings = @{
    StartLevel  = 1
    GhostPiece  = $true
    ShowGrid    = $true
    BlockStyle  = "Solid"   # Solid, Brackets, Hash, Blocks
    LockDelayMs = 500       # 0, 300, 500, 750
    Sound       = $true
}

function Ensure-SaveDir {
    if (-not (Test-Path $script:SaveDir)) {
        New-Item -ItemType Directory -Path $script:SaveDir -Force | Out-Null
    }
}

function Load-Settings {
    $s = $script:DefaultSettings.Clone()
    if (Test-Path $script:SettingsPath) {
        try {
            $raw = Get-Content $script:SettingsPath -Raw | ConvertFrom-Json
            foreach ($k in @($s.Keys)) {
                if ($null -ne $raw.$k) { $s[$k] = $raw.$k }
            }
        } catch {}
    }
    return $s
}

function Save-Settings {
    Ensure-SaveDir
    $script:Settings | ConvertTo-Json -Depth 4 | Set-Content -Path $script:SettingsPath -Encoding UTF8
}

function Load-HighScores {
    $data = @{ Marathon = @(); Sprint = @(); Ultra = @() }
    if (Test-Path $script:ScoresPath) {
        try {
            $raw = Get-Content $script:ScoresPath -Raw | ConvertFrom-Json
            foreach ($m in @("Marathon", "Sprint", "Ultra")) {
                if ($null -ne $raw.$m) {
                    $data[$m] = @($raw.$m)
                }
            }
        } catch {}
    }
    return $data
}

function Save-HighScores {
    Ensure-SaveDir
    $out = @{
        Marathon = @($script:HighScores.Marathon)
        Sprint   = @($script:HighScores.Sprint)
        Ultra    = @($script:HighScores.Ultra)
    }
    ConvertTo-Json -InputObject $out -Depth 5 | Set-Content -Path $script:ScoresPath -Encoding UTF8
}

$script:Settings   = Load-Settings
$script:HighScores = Load-HighScores

# --- Async Sound Engine (Windows Console.Beep via Background Runspace) ---
$script:IsWin = ($PSVersionTable.PSEdition -eq 'Desktop' -or $IsWindows)
$script:SoundQueue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[int[]]'
$script:SoundState = [hashtable]::Synchronized(@{ Stop = $false })
$script:SoundRS = $null
$script:SoundPS = $null

if ($script:IsWin) {
    try {
        $script:SoundRS = [runspacefactory]::CreateRunspace()
        $script:SoundRS.Open()
        $script:SoundRS.SessionStateProxy.SetVariable("SoundQueue", $script:SoundQueue)
        $script:SoundRS.SessionStateProxy.SetVariable("SoundState", $script:SoundState)
        $script:SoundPS = [powershell]::Create()
        $script:SoundPS.Runspace = $script:SoundRS
        [void]$script:SoundPS.AddScript({
            while (-not $SoundState.Stop) {
                $item = $null
                if ($SoundQueue.TryDequeue([ref]$item)) {
                    try {
                        if ($item[0] -ge 37) {
                            [Console]::Beep($item[0], $item[1])
                        } else {
                            Start-Sleep -Milliseconds $item[1]
                        }
                    } catch {}
                } else {
                    Start-Sleep -Milliseconds 10
                }
            }
        })
        [void]$script:SoundPS.BeginInvoke()
    } catch {
        $script:IsWin = $false
    }
}

function Play-SFX([string]$type) {
    if (-not $script:Settings.Sound -or -not $script:IsWin) { return }
    $notes = switch ($type) {
        "Move"     { ,@(@(320, 18)) }
        "Rotate"   { ,@(@(480, 22)) }
        "Lock"     { ,@(@(200, 30)) }
        "HardDrop" { ,@(@(160, 25), @(240, 25)) }
        "Hold"     { ,@(@(400, 25), @(600, 30)) }
        "MenuMove" { ,@(@(520, 18)) }
        "MenuOk"   { ,@(@(520, 30), @(780, 45)) }
        "Clear"    { ,@(@(523, 45), @(659, 45), @(784, 60)) }
        "Tetris"   { ,@(@(523, 50), @(659, 50), @(784, 50), @(1046, 110)) }
        "TSpin"    { ,@(@(587, 45), @(784, 45), @(987, 45), @(1174, 100)) }
        "LevelUp"  { ,@(@(440, 50), @(554, 50), @(659, 50), @(880, 120)) }
        "GameOver" { ,@(@(440, 90), @(392, 90), @(349, 90), @(293, 180)) }
        "Victory"  { ,@(@(523, 60), @(659, 60), @(784, 60), @(1046, 140), @(784, 60), @(1046, 180)) }
        default    { @() }
    }
    if ($type -in @("Clear", "Tetris", "TSpin", "LevelUp", "GameOver", "Victory", "MenuOk")) {
        $tmp = $null
        while ($script:SoundQueue.TryDequeue([ref]$tmp)) {}
    }
    foreach ($n in $notes) {
        if ($script:SoundQueue.Count -lt 8) {
            $script:SoundQueue.Enqueue([int[]]$n)
        }
    }
}

# --- Constants, Colors & Tetromino Definitions ---
$script:BoardW = 10
$script:BoardH = 20
$script:BoardX = 18
$script:BoardY = 1

$script:Colors = @(
    [ConsoleColor]::Black,      # 0: Empty
    [ConsoleColor]::Cyan,       # 1: I
    [ConsoleColor]::Yellow,     # 2: O
    [ConsoleColor]::Magenta,    # 3: T
    [ConsoleColor]::Green,      # 4: S
    [ConsoleColor]::Red,        # 5: Z
    [ConsoleColor]::Blue,       # 6: J
    [ConsoleColor]::DarkYellow  # 7: L
)

$shapeDefs = @(
    @("....", "1111", "....", "...."), # 0: I
    @("22",   "22"),                   # 1: O
    @(".3.",  "333",  "..."),          # 2: T
    @(".44",  "44.",  "..."),          # 3: S
    @("55.",  ".55",  "..."),          # 4: Z
    @("6..",  "666",  "..."),          # 5: J
    @("..7",  "777",  "...")           # 6: L
)

function ConvertTo-ShapeMatrix([string[]]$rows) {
    $n = $rows.Count
    $m = New-Object 'int[,]' $n, $n
    for ($r = 0; $r -lt $n; $r++) {
        for ($c = 0; $c -lt $n; $c++) {
            $ch = $rows[$r][$c]
            if ($ch -ne '.') {
                $m[$r, $c] = [int]::Parse($ch.ToString())
            }
        }
    }
    return ,$m
}

$script:Shapes = @()
foreach ($def in $shapeDefs) {
    $script:Shapes += ,(ConvertTo-ShapeMatrix $def)
}

# SRS Kick Tables (dx, dy where +dy is DOWN in grid coords)
$script:KicksJLSTZ = @(
    @(@(0,0), @(-1,0), @(-1,-1), @(0, 2), @(-1, 2)), # 0 -> 1
    @(@(0,0), @( 1,0), @( 1, 1), @(0,-2), @( 1,-2)), # 1 -> 2
    @(@(0,0), @( 1,0), @( 1,-1), @(0, 2), @( 1, 2)), # 2 -> 3
    @(@(0,0), @(-1,0), @(-1, 1), @(0,-2), @(-1,-2))  # 3 -> 0
)

$script:KicksI = @(
    @(@(0,0), @(-2,0), @( 1,0), @(-2, 1), @( 1,-2)), # 0 -> 1
    @(@(0,0), @(-1,0), @( 2,0), @(-1,-2), @( 2, 1)), # 1 -> 2
    @(@(0,0), @( 2,0), @(-1,0), @( 2,-1), @(-1, 2)), # 2 -> 3
    @(@(0,0), @( 1,0), @(-2,0), @( 1, 2), @(-2,-1))  # 3 -> 0
)

function Get-SrsKicks([int]$pieceIdx, [int]$oldRot, [int]$newRot) {
    $table = if ($pieceIdx -eq 0) { $script:KicksI } else { $script:KicksJLSTZ }
    if ((($oldRot + 1) % 4) -eq $newRot) {
        return ,$table[$oldRot]
    } else {
        $fwd = $table[$newRot]
        $rev = @()
        foreach ($k in $fwd) {
            $rev += ,@((-$k[0]), (-$k[1]))
        }
        return ,$rev
    }
}

function Rotate-ShapeCW([int[,]]$shape) {
    $n = $shape.GetLength(0)
    $res = New-Object 'int[,]' $n, $n
    for ($r = 0; $r -lt $n; $r++) {
        for ($c = 0; $c -lt $n; $c++) {
            $res[$c, ($n - 1 - $r)] = $shape[$r, $c]
        }
    }
    return ,$res
}

function Rotate-ShapeCCW([int[,]]$shape) {
    $n = $shape.GetLength(0)
    $res = New-Object 'int[,]' $n, $n
    for ($r = 0; $r -lt $n; $r++) {
        for ($c = 0; $c -lt $n; $c++) {
            $res[($n - 1 - $c), $r] = $shape[$r, $c]
        }
    }
    return ,$res
}

# --- Drawing Helpers ---
function Write-At([int]$x, [int]$y, [string]$text, [ConsoleColor]$fg = [ConsoleColor]::Gray, [ConsoleColor]$bg = [ConsoleColor]::Black) {
    if ($x -lt 0 -or $y -lt 0 -or $y -ge [Console]::WindowHeight) { return }
    [Console]::SetCursorPosition($x, $y)
    [Console]::ForegroundColor = $fg
    [Console]::BackgroundColor = $bg
    [Console]::Write($text)
}

function Draw-Box([int]$x, [int]$y, [int]$w, [int]$h, [ConsoleColor]$borderFg = [ConsoleColor]::DarkCyan, [ConsoleColor]$fillBg = [ConsoleColor]::Black, [string]$title = "") {
    $horiz = "-" * ($w - 2)
    Write-At $x $y ("+" + $horiz + "+") $borderFg $fillBg
    $inner = " " * ($w - 2)
    for ($r = 1; $r -lt ($h - 1); $r++) {
        Write-At $x ($y + $r) ("|" + $inner + "|") $borderFg $fillBg
    }
    Write-At $x ($y + $h - 1) ("+" + $horiz + "+") $borderFg $fillBg
    if ($title -ne "") {
        $tx = $x + [Math]::Floor(($w - $title.Length) / 2)
        Write-At $tx $y $title ([ConsoleColor]::White) $fillBg
    }
}

function Draw-Block([int]$x, [int]$y, [int]$colorIdx) {
    $col = $script:Colors[$colorIdx]
    switch ($script:Settings.BlockStyle) {
        "Solid"    { Write-At $x $y "  " $col $col }
        "Brackets" { Write-At $x $y "[]" $col ([ConsoleColor]::Black) }
        "Hash"     { Write-At $x $y "##" $col ([ConsoleColor]::Black) }
        "Blocks"   {
            $ch = ([char]0x2588).ToString()
            Write-At $x $y ($ch + $ch) $col ([ConsoleColor]::Black)
        }
        default    { Write-At $x $y "  " $col $col }
    }
}

function Draw-GhostBlock([int]$x, [int]$y) {
    $glyph = if ($script:Settings.BlockStyle -eq "Brackets") { "()" } else { "[]" }
    Write-At $x $y $glyph ([ConsoleColor]::DarkGray) ([ConsoleColor]::Black)
}

function Draw-EmptyCell([int]$x, [int]$y) {
    $glyph = if ($script:Settings.ShowGrid) { " ." } else { "  " }
    Write-At $x $y $glyph ([ConsoleColor]::DarkGray) ([ConsoleColor]::Black)
}

function Draw-MiniPiece([int]$pieceIdx, [int]$ix, [int]$iy, [bool]$dimmed = $false) {
    for ($r = 0; $r -lt 3; $r++) {
        Write-At $ix ($iy + $r) "        " ([ConsoleColor]::Black) ([ConsoleColor]::Black)
    }
    if ($pieceIdx -lt 0) { return }

    $shape = $script:Shapes[$pieceIdx]
    $n = $shape.GetLength(0)
    $xOff = switch ($pieceIdx) {
        0 { 0 } # I (4 wide)
        1 { 2 } # O (2 wide)
        default { 1 } # 3 wide
    }

    for ($r = 0; $r -lt $n; $r++) {
        for ($c = 0; $c -lt $n; $c++) {
            $val = $shape[$r, $c]
            if ($val -ne 0) {
                $px = $ix + $xOff + ($c * 2)
                $py = $iy + $r
                if ($py -lt ($iy + 3)) {
                    if ($dimmed) {
                        Write-At $px $py "[]" ([ConsoleColor]::DarkGray) ([ConsoleColor]::Black)
                    } else {
                        Draw-Block $px $py $val
                    }
                }
            }
        }
    }
}

function Format-Duration([double]$sec) {
    if ($sec -lt 0) { $sec = 0 }
    $ts = [TimeSpan]::FromSeconds([Math]::Floor($sec))
    return ("{0:00}:{1:00}" -f [int]$ts.TotalMinutes, $ts.Seconds)
}

# --- Game Logic Helpers ---
function Get-NextBagPiece {
    if ($script:Bag.Count -eq 0) {
        $script:Bag = @(0..6 | Get-Random -Count 7)
    }
    $idx = $script:Bag[0]
    if ($script:Bag.Count -eq 1) {
        $script:Bag = @()
    } else {
        $script:Bag = @($script:Bag[1..($script:Bag.Count - 1)])
    }
    return $idx
}

function Test-Collision([int[,]]$shape, [int]$px, [int]$py) {
    $n = $shape.GetLength(0)
    for ($r = 0; $r -lt $n; $r++) {
        for ($c = 0; $c -lt $n; $c++) {
            if ($shape[$r, $c] -ne 0) {
                $bx = $px + $c
                $by = $py + $r
                if ($bx -lt 0 -or $bx -ge $script:BoardW -or $by -ge $script:BoardH) {
                    return $true
                }
                if ($by -ge 0 -and $script:Board[$by, $bx] -ne 0) {
                    return $true
                }
            }
        }
    }
    return $false
}

function Test-TSpin {
    if ($script:CurIdx -ne 2 -or -not $script:LastWasRotate) { return "None" }
    $corners = @(
        @($script:CurX,     $script:CurY),
        @($script:CurX + 2, $script:CurY),
        @($script:CurX,     $script:CurY + 2),
        @($script:CurX + 2, $script:CurY + 2)
    )
    $filled = @(0, 0, 0, 0)
    $count = 0
    for ($i = 0; $i -lt 4; $i++) {
        $cx = $corners[$i][0]
        $cy = $corners[$i][1]
        if ($cx -lt 0 -or $cx -ge $script:BoardW -or $cy -ge $script:BoardH -or ($cy -ge 0 -and $script:Board[$cy, $cx] -ne 0)) {
            $filled[$i] = 1
            $count++
        }
    }
    if ($count -lt 3) { return "None" }

    $frontPairs = @(
        @(0, 1), # rot 0: top corners
        @(1, 3), # rot 1: right corners
        @(2, 3), # rot 2: bottom corners
        @(0, 2)  # rot 3: left corners
    )
    $fp = $frontPairs[$script:RotState]
    if (($filled[$fp[0]] -eq 1 -and $filled[$fp[1]] -eq 1) -or $script:LastKickIdx -eq 4) {
        return "Full"
    }
    return "Mini"
}

function Set-Callout([string]$line1, [string]$line2, [ConsoleColor]$fg = [ConsoleColor]::Yellow) {
    $script:Callout1 = $line1
    $script:Callout2 = $line2
    $script:CalloutFg = $fg
    $script:CalloutUntil = $script:GameWatch.ElapsedMilliseconds + 2200
    Draw-Callout
}

function Draw-Callout {
    $cx = 2
    $cy = 18
    if ($script:GameWatch.ElapsedMilliseconds -gt $script:CalloutUntil) {
        $script:Callout1 = ""
        $script:Callout2 = ""
    }
    $t1 = $script:Callout1.PadRight(12).Substring(0, 12)
    $t2 = $script:Callout2.PadRight(12).Substring(0, 12)
    Write-At ($cx + 1) ($cy + 1) $t1 $script:CalloutFg ([ConsoleColor]::Black)
    Write-At ($cx + 1) ($cy + 2) $t2 ([ConsoleColor]::White) ([ConsoleColor]::Black)
}

function Reset-PrevBuffer {
    for ($r = 0; $r -lt $script:BoardH; $r++) {
        for ($c = 0; $c -lt $script:BoardW; $c++) {
            $script:PrevBuf[$r, $c] = -99
        }
    }
}

function Draw-GameLayout {
    [Console]::BackgroundColor = [ConsoleColor]::Black
    [Console]::Clear()

    # Left Sidebar: Hold + Stats + Event Callout
    Draw-Box 2 1 14 6 ([ConsoleColor]::DarkCyan) ([ConsoleColor]::Black) " HOLD [C] "

    Write-At 2 8  "SCORE:" ([ConsoleColor]::Gray)
    Write-At 2 10 "BEST:"  ([ConsoleColor]::Gray)

    Draw-Box 2 18 14 4 ([ConsoleColor]::DarkGray) ([ConsoleColor]::Black)

    # Center Board Frame
    Draw-Box $script:BoardX $script:BoardY (($script:BoardW * 2) + 2) ($script:BoardH + 2) ([ConsoleColor]::White) ([ConsoleColor]::Black)

    $modeLabel = ("  " + $script:Mode.ToUpper() + " MODE  ")
    $mx = $script:BoardX + [Math]::Floor((($script:BoardW * 2 + 2) - $modeLabel.Length) / 2)
    Write-At $mx 23 $modeLabel ([ConsoleColor]::Cyan) ([ConsoleColor]::Black)

    # Right Sidebar: Next 3 Queue + Controls
    Draw-Box 42 1 12 14 ([ConsoleColor]::DarkCyan) ([ConsoleColor]::Black) " NEXT "
    Write-At 42 6  "+----------+" ([ConsoleColor]::DarkGray)
    Write-At 42 10 "+----------+" ([ConsoleColor]::DarkGray)

    Write-At 42 16 "CONTROLS" ([ConsoleColor]::White)
    Write-At 42 17 "Arrows/WASD : Move/Drop" ([ConsoleColor]::Gray)
    Write-At 42 18 "Up / X      : Rotate CW" ([ConsoleColor]::Gray)
    Write-At 42 19 "Z           : Rotate CCW" ([ConsoleColor]::Gray)
    Write-At 42 20 "Space       : Hard Drop" ([ConsoleColor]::Gray)
    Write-At 42 21 "C           : Hold Piece" ([ConsoleColor]::Gray)
    Write-At 42 22 "P / Esc     : Pause Menu" ([ConsoleColor]::Gray)
}

function Draw-GameSidebar {
    # Hold Piece
    Draw-MiniPiece $script:HoldIdx 4 3 (-not $script:CanHold)

    # Next 3 Queue
    Draw-MiniPiece $script:NextQueue[0] 44 3  $false
    Draw-MiniPiece $script:NextQueue[1] 44 7  $false
    Draw-MiniPiece $script:NextQueue[2] 44 11 $false

    # Left Stats
    Write-At 3 9  ("{0,-11}" -f $script:Score) ([ConsoleColor]::Yellow)
    Write-At 3 11 ("{0,-11}" -f $script:BestScore) ([ConsoleColor]::DarkYellow)

    $lineStr = if ($script:Mode -eq "Sprint") { "{0}/40" -f [Math]::Min(40, $script:Lines) } else { "$($script:Lines)" }
    Write-At 2 13 ("LINES: {0,-6}" -f $lineStr) ([ConsoleColor]::Green)
    Write-At 2 14 ("LEVEL: {0,-6}" -f $script:Level) ([ConsoleColor]::Cyan)

    Draw-GameTimeAndPPS
}

function Draw-GameTimeAndPPS {
    $elapsed = $script:GameWatch.Elapsed.TotalSeconds
    if ($script:Mode -eq "Ultra") {
        $rem = [Math]::Max(0, 120 - $elapsed)
        $tCol = if ($rem -le 15) { [ConsoleColor]::Red } else { [ConsoleColor]::White }
        Write-At 2 15 ("TIME : {0,-6}" -f (Format-Duration $rem)) $tCol
    } else {
        Write-At 2 15 ("TIME : {0,-6}" -f (Format-Duration $elapsed)) ([ConsoleColor]::White)
    }
    $pps = if ($elapsed -gt 0.5) { $script:PiecesPlaced / $elapsed } else { 0.0 }
    Write-At 2 16 ("PPS  : {0:0.00} " -f $pps) ([ConsoleColor]::Gray)
}

function Draw-Board {
    $view = New-Object 'int[,]' $script:BoardH, $script:BoardW
    for ($r = 0; $r -lt $script:BoardH; $r++) {
        for ($c = 0; $c -lt $script:BoardW; $c++) {
            $view[$r, $c] = $script:Board[$r, $c]
        }
    }

    if ($script:Settings.GhostPiece -and $null -ne $script:CurShape) {
        $ghostY = $script:CurY
        while (-not (Test-Collision $script:CurShape $script:CurX ($ghostY + 1))) {
            $ghostY++
        }
        $n = $script:CurShape.GetLength(0)
        for ($r = 0; $r -lt $n; $r++) {
            for ($c = 0; $c -lt $n; $c++) {
                if ($script:CurShape[$r, $c] -ne 0) {
                    $bx = $script:CurX + $c
                    $by = $ghostY + $r
                    if ($by -ge 0 -and $by -lt $script:BoardH -and $bx -ge 0 -and $bx -lt $script:BoardW) {
                        if ($view[$by, $bx] -eq 0) { $view[$by, $bx] = -1 }
                    }
                }
            }
        }
    }

    if ($null -ne $script:CurShape) {
        $n = $script:CurShape.GetLength(0)
        for ($r = 0; $r -lt $n; $r++) {
            for ($c = 0; $c -lt $n; $c++) {
                if ($script:CurShape[$r, $c] -ne 0) {
                    $bx = $script:CurX + $c
                    $by = $script:CurY + $r
                    if ($by -ge 0 -and $by -lt $script:BoardH -and $bx -ge 0 -and $bx -lt $script:BoardW) {
                        $view[$by, $bx] = $script:CurShape[$r, $c]
                    }
                }
            }
        }
    }

    for ($r = 0; $r -lt $script:BoardH; $r++) {
        for ($c = 0; $c -lt $script:BoardW; $c++) {
            $val = $view[$r, $c]
            if ($val -ne $script:PrevBuf[$r, $c]) {
                $script:PrevBuf[$r, $c] = $val
                $sx = $script:BoardX + 1 + ($c * 2)
                $sy = $script:BoardY + 1 + $r
                if ($val -eq 0) {
                    Draw-EmptyCell $sx $sy
                } elseif ($val -eq -1) {
                    Draw-GhostBlock $sx $sy
                } else {
                    Draw-Block $sx $sy $val
                }
            }
        }
    }
}

function Flash-ClearedRows([int[]]$rows) {
    if ($rows.Count -eq 0) { return }
    foreach ($r in $rows) {
        $sy = $script:BoardY + 1 + $r
        Write-At ($script:BoardX + 1) $sy (" " * ($script:BoardW * 2)) ([ConsoleColor]::White) ([ConsoleColor]::White)
    }
    Start-Sleep -Milliseconds 65
    foreach ($r in $rows) {
        $sy = $script:BoardY + 1 + $r
        Write-At ($script:BoardX + 1) $sy ("=" * ($script:BoardW * 2)) ([ConsoleColor]::Yellow) ([ConsoleColor]::DarkGray)
    }
    Start-Sleep -Milliseconds 50
    Reset-PrevBuffer
}

function Lock-ActivePiece {
    $tspin = Test-TSpin
    $n = $script:CurShape.GetLength(0)
    $aboveTop = $false
    for ($r = 0; $r -lt $n; $r++) {
        for ($c = 0; $c -lt $n; $c++) {
            if ($script:CurShape[$r, $c] -ne 0) {
                $bx = $script:CurX + $c
                $by = $script:CurY + $r
                if ($by -lt 0) {
                    $aboveTop = $true
                } else {
                    $script:Board[$by, $bx] = $script:CurShape[$r, $c]
                }
            }
        }
    }

    $script:PiecesPlaced++
    $script:CanHold = $true

    if ($aboveTop) {
        if ($script:Mode -eq "Zen") {
            $script:Board = New-Object 'int[,]' $script:BoardH, $script:BoardW
            Reset-PrevBuffer
            Set-Callout "ZEN RESET" "Keep Chilling" ([ConsoleColor]::Green)
            return
        } else {
            $script:GameOver = $true
            return
        }
    }

    # Check full lines
    $fullRows = @()
    for ($r = 0; $r -lt $script:BoardH; $r++) {
        $full = $true
        for ($c = 0; $c -lt $script:BoardW; $c++) {
            if ($script:Board[$r, $c] -eq 0) { $full = $false; break }
        }
        if ($full) { $fullRows += $r }
    }

    $cleared = $fullRows.Count
    if ($cleared -gt 0) {
        # Render locked piece first, then flash rows
        $script:CurShape = $null
        Draw-Board
        Flash-ClearedRows $fullRows

        # Collapse rows
        for ($idx = 0; $idx -lt $fullRows.Count; $idx++) {
            $row = $fullRows[$idx]
            for ($rr = $row; $rr -gt 0; $rr--) {
                for ($c = 0; $c -lt $script:BoardW; $c++) {
                    $script:Board[$rr, $c] = $script:Board[$rr - 1, $c]
                }
            }
            for ($c = 0; $c -lt $script:BoardW; $c++) {
                $script:Board[0, $c] = 0
            }
        }

        $script:Combo++
        $basePts = 0
        $isDifficult = $false
        $label1 = ""
        $labelColor = [ConsoleColor]::Cyan

        if ($tspin -eq "Full") {
            $script:TSpinCount++
            $isDifficult = $true
            $labelColor = [ConsoleColor]::Magenta
            $basePts = switch ($cleared) { 1 { 800 } 2 { 1200 } default { 1600 } }
            $label1 = switch ($cleared) { 1 { "T-SPIN SNGL" } 2 { "T-SPIN DBL!" } default { "T-SPIN TRP!" } }
            Play-SFX "TSpin"
        } elseif ($tspin -eq "Mini") {
            $script:TSpinCount++
            $isDifficult = $true
            $labelColor = [ConsoleColor]::Magenta
            $basePts = if ($cleared -eq 1) { 200 } else { 400 }
            $label1 = "MINI T-SPIN"
            Play-SFX "TSpin"
        } else {
            switch ($cleared) {
                1 { $basePts = 100; $script:Singles++; $label1 = "SINGLE"; Play-SFX "Clear" }
                2 { $basePts = 300; $script:Doubles++; $label1 = "DOUBLE!"; $labelColor = [ConsoleColor]::Green; Play-SFX "Clear" }
                3 { $basePts = 500; $script:Triples++; $label1 = "TRIPLE!!"; $labelColor = [ConsoleColor]::Yellow; Play-SFX "Clear" }
                4 { $basePts = 800; $script:Tetrises++; $isDifficult = $true; $label1 = "TETRIS!!"; $labelColor = [ConsoleColor]::Cyan; Play-SFX "Tetris" }
            }
        }

        $b2bMult = 1.0
        $label2 = ""
        if ($isDifficult) {
            if ($script:BackToBack) {
                $b2bMult = 1.5
                $label2 = "B2B x1.5!"
            }
            $script:BackToBack = $true
        } else {
            $script:BackToBack = $false
        }

        $comboBonus = if ($script:Combo -gt 0) { 50 * $script:Combo * $script:Level } else { 0 }
        if ($script:Combo -gt 0) {
            $label2 = if ($label2 -ne "") { "B2B + CMBx$($script:Combo)" } else { "COMBO x$($script:Combo)" }
        }

        $gained = [int]($basePts * $script:Level * $b2bMult) + $comboBonus
        $script:Score += $gained
        if ($label2 -eq "") { $label2 = "+$gained" }
        Set-Callout $label1 $label2 $labelColor

        $oldLvl = $script:Level
        $script:Lines += $cleared
        if ($script:Mode -eq "Marathon") {
            $script:Level = [Math]::Max($script:Settings.StartLevel, [Math]::Floor($script:Lines / 10) + 1)
            if ($script:Level -gt $oldLvl) {
                Play-SFX "LevelUp"
                Set-Callout "LEVEL UP!" "Level $($script:Level)" ([ConsoleColor]::Yellow)
            }
        }

        if ($script:Mode -eq "Sprint" -and $script:Lines -ge 40) {
            $script:Victory = $true
            $script:GameOver = $true
        }
    } else {
        $script:Combo = -1
        if ($tspin -ne "None") {
            $script:TSpinCount++
            $pts = if ($tspin -eq "Full") { 400 } else { 100 }
            $script:Score += $pts * $script:Level
            Set-Callout "T-SPIN!" "+$($pts * $script:Level)" ([ConsoleColor]::Magenta)
            Play-SFX "TSpin"
        } else {
            Play-SFX "Lock"
        }
    }
}

function Spawn-Piece([int]$forcedIdx = -1) {
    if ($forcedIdx -ge 0) {
        $script:CurIdx = $forcedIdx
    } else {
        $script:CurIdx = $script:NextQueue[0]
        $script:NextQueue = @($script:NextQueue[1], $script:NextQueue[2], (Get-NextBagPiece))
    }

    $script:CurShape = $script:Shapes[$script:CurIdx]
    $script:RotState = 0
    $n = $script:CurShape.GetLength(0)
    $script:CurX = [Math]::Floor(($script:BoardW - $n) / 2)
    $script:CurY = 0
    $script:LockTimer = $null
    $script:LockResets = 0
    $script:LastWasRotate = $false
    $script:LastKickIdx = 0

    if (Test-Collision $script:CurShape $script:CurX $script:CurY) {
        if ($script:Mode -eq "Zen") {
            $script:Board = New-Object 'int[,]' $script:BoardH, $script:BoardW
            Reset-PrevBuffer
            Set-Callout "ZEN RESET" "Board Cleared" ([ConsoleColor]::Green)
        } else {
            $script:GameOver = $true
        }
    }
    Draw-GameSidebar
}

function Try-Rotate([bool]$cw) {
    if ($script:CurIdx -eq 1) { return $false } # O-piece doesn't rotate
    $oldRot = $script:RotState
    $newRot = if ($cw) { ($oldRot + 1) % 4 } else { ($oldRot + 3) % 4 }
    $rotShape = if ($cw) { Rotate-ShapeCW $script:CurShape } else { Rotate-ShapeCCW $script:CurShape }
    $kicks = Get-SrsKicks $script:CurIdx $oldRot $newRot

    for ($i = 0; $i -lt $kicks.Count; $i++) {
        $kx = $kicks[$i][0]
        $ky = $kicks[$i][1]
        if (-not (Test-Collision $rotShape ($script:CurX + $kx) ($script:CurY + $ky))) {
            $script:CurShape = $rotShape
            $script:CurX += $kx
            $script:CurY += $ky
            $script:RotState = $newRot
            $script:LastWasRotate = $true
            $script:LastKickIdx = $i
            Play-SFX "Rotate"
            return $true
        }
    }
    return $false
}

function Init-Game([string]$mode) {
    $script:Mode = $mode
    $script:Board = New-Object 'int[,]' $script:BoardH, $script:BoardW
    $script:PrevBuf = New-Object 'int[,]' $script:BoardH, $script:BoardW
    Reset-PrevBuffer

    $script:Bag = @()
    $script:NextQueue = @((Get-NextBagPiece), (Get-NextBagPiece), (Get-NextBagPiece))
    $script:HoldIdx = -1
    $script:CanHold = $true

    $script:Score = 0
    $script:Lines = 0
    $script:Level = if ($mode -eq "Marathon") { $script:Settings.StartLevel } else { 1 }
    $script:Combo = -1
    $script:BackToBack = $false
    $script:PiecesPlaced = 0
    $script:Singles = 0
    $script:Doubles = 0
    $script:Triples = 0
    $script:Tetrises = 0
    $script:TSpinCount = 0

    $script:GameOver = $false
    $script:Victory = $false
    $script:Callout1 = ""
    $script:Callout2 = ""
    $script:CalloutFg = [ConsoleColor]::Yellow
    $script:CalloutUntil = 0

    $script:BestScore = 0
    if ($script:HighScores.ContainsKey($mode) -and $script:HighScores[$mode].Count -gt 0) {
        if ($mode -eq "Sprint") {
            $script:BestScore = $script:HighScores[$mode][0].Score
        } else {
            $script:BestScore = $script:HighScores[$mode][0].Score
        }
    }

    $script:GameWatch = [System.Diagnostics.Stopwatch]::StartNew()
    Draw-GameLayout
    Spawn-Piece
    Draw-Board
}

# --- Pause Menu ---
function Show-PauseMenu {
    $script:GameWatch.Stop()
    $items = @("Resume Game", "Restart Mode", "Settings", "Quit to Main Menu")
    $sel = 0

    $drawPause = {
        Draw-Box 20 7 18 10 ([ConsoleColor]::Yellow) ([ConsoleColor]::DarkBlue) " PAUSED "
        for ($i = 0; $i -lt $items.Count; $i++) {
            $prefix = if ($i -eq $sel) { "> " } else { "  " }
            $fg = if ($i -eq $sel) { [ConsoleColor]::Yellow } else { [ConsoleColor]::White }
            Write-At 21 (9 + $i * 2) ($prefix + $items[$i].PadRight(14)) $fg ([ConsoleColor]::DarkBlue)
        }
    }

    & $drawPause
    while ($true) {
        $k = [Console]::ReadKey($true)
        switch ($k.Key) {
            { $_ -in [ConsoleKey]::UpArrow, [ConsoleKey]::W } {
                $sel = ($sel + $items.Count - 1) % $items.Count
                Play-SFX "MenuMove"
                & $drawPause
            }
            { $_ -in [ConsoleKey]::DownArrow, [ConsoleKey]::S } {
                $sel = ($sel + 1) % $items.Count
                Play-SFX "MenuMove"
                & $drawPause
            }
            { $_ -in [ConsoleKey]::P, [ConsoleKey]::Escape } {
                $sel = 0
                break
            }
            { $_ -in [ConsoleKey]::Enter, [ConsoleKey]::Spacebar } {
                Play-SFX "MenuOk"
                switch ($sel) {
                    0 {
                        Reset-PrevBuffer
                        Draw-GameLayout
                        Draw-GameSidebar
                        Draw-Board
                        $script:GameWatch.Start()
                        return "Resume"
                    }
                    1 { return "Restart" }
                    2 {
                        Show-SettingsScreen
                        Reset-PrevBuffer
                        Draw-GameLayout
                        Draw-GameSidebar
                        Draw-Board
                        & $drawPause
                    }
                    3 { return "Menu" }
                }
            }
        }
        if ($k.Key -in @([ConsoleKey]::P, [ConsoleKey]::Escape)) {
            Reset-PrevBuffer
            Draw-GameLayout
            Draw-GameSidebar
            Draw-Board
            $script:GameWatch.Start()
            return "Resume"
        }
    }
}

# --- High Score Qualification & Initials Input ---
function Check-SaveHighScore([double]$elapsedSec) {
    if ($script:Mode -eq "Zen") { return $false }
    if ($script:Mode -eq "Sprint" -and -not $script:Victory) { return $false }
    if ($script:Score -le 0 -and $script:Mode -ne "Sprint") { return $false }

    $list = @($script:HighScores[$script:Mode])
    $qualifies = $false
    if ($list.Count -lt 10) {
        $qualifies = $true
    } elseif ($script:Mode -eq "Sprint") {
        if ($elapsedSec -lt $list[-1].TimeSec) { $qualifies = $true }
    } else {
        if ($script:Score -gt $list[-1].Score) { $qualifies = $true }
    }

    if (-not $qualifies) { return $false }

    # Prompt 3-letter initials
    Draw-Box 16 14 44 6 ([ConsoleColor]::Yellow) ([ConsoleColor]::DarkBlue) " NEW HIGH SCORE! "
    Write-At 18 16 "Enter 3 initials (A-Z / 0-9) + Enter:" ([ConsoleColor]::White) ([ConsoleColor]::DarkBlue)
    $chars = @('A', 'A', 'A')
    $pos = 0

    $drawInitials = {
        for ($i = 0; $i -lt 3; $i++) {
            $fg = if ($i -eq $pos) { [ConsoleColor]::Black } else { [ConsoleColor]::Yellow }
            $bg = if ($i -eq $pos) { [ConsoleColor]::Yellow } else { [ConsoleColor]::DarkBlue }
            Write-At (34 + $i * 3) 18 (" " + $chars[$i] + " ") $fg $bg
        }
    }

    & $drawInitials
    while ($true) {
        $k = [Console]::ReadKey($true)
        if ($k.Key -eq [ConsoleKey]::Enter) {
            Play-SFX "MenuOk"
            break
        } elseif ($k.Key -eq [ConsoleKey]::LeftArrow) {
            $pos = ($pos + 2) % 3
            & $drawInitials
        } elseif ($k.Key -eq [ConsoleKey]::RightArrow) {
            $pos = ($pos + 1) % 3
            & $drawInitials
        } elseif ($k.Key -eq [ConsoleKey]::UpArrow) {
            $code = [int][char]$chars[$pos]
            $chars[$pos] = if ($code -ge 90) { 'A' } else { [char]($code + 1) }
            & $drawInitials
        } elseif ($k.Key -eq [ConsoleKey]::DownArrow) {
            $code = [int][char]$chars[$pos]
            $chars[$pos] = if ($code -le 65) { 'Z' } else { [char]($code - 1) }
            & $drawInitials
        } elseif ($k.Key -eq [ConsoleKey]::Backspace) {
            if ($pos -gt 0) { $pos-- }
            & $drawInitials
        } elseif ($k.KeyChar -match '[a-zA-Z0-9]') {
            $chars[$pos] = $k.KeyChar.ToString().ToUpper()[0]
            if ($pos -lt 2) { $pos++ }
            Play-SFX "MenuMove"
            & $drawInitials
        }
    }

    $name = ($chars -join "")
    $entry = [PSCustomObject]@{
        Name    = $name
        Score   = $script:Score
        Lines   = $script:Lines
        Level   = $script:Level
        TimeSec = [Math]::Round($elapsedSec, 2)
        Date    = (Get-Date).ToString("yyyy-MM-dd")
    }

    $newList = @($list + $entry)
    if ($script:Mode -eq "Sprint") {
        $newList = @($newList | Sort-Object TimeSec, @{Expression = "Score"; Descending = $true} | Select-Object -First 10)
    } else {
        $newList = @($newList | Sort-Object @{Expression = "Score"; Descending = $true}, @{Expression = "Lines"; Descending = $true} | Select-Object -First 10)
    }
    $script:HighScores[$script:Mode] = $newList
    Save-HighScores
    return $true
}

function Get-RankGrade([double]$elapsedSec) {
    if ($script:Mode -eq "Sprint") {
        if (-not $script:Victory) { return "D" }
        if ($elapsedSec -lt 45) { return "S+" }
        if ($elapsedSec -lt 65) { return "S" }
        if ($elapsedSec -lt 90) { return "A" }
        if ($elapsedSec -lt 130) { return "B" }
        return "C"
    }
    if ($script:Score -ge 50000) { return "S+" }
    if ($script:Score -ge 25000) { return "S" }
    if ($script:Score -ge 12000) { return "A" }
    if ($script:Score -ge 5000)  { return "B" }
    if ($script:Score -ge 1500)  { return "C" }
    return "D"
}

function Show-GameOverScreen {
    $script:GameWatch.Stop()
    $elapsed = $script:GameWatch.Elapsed.TotalSeconds
    if ($script:Victory) { Play-SFX "Victory" } else { Play-SFX "GameOver" }

    $title = if ($script:Victory) { " VICTORY! " } else { " GAME OVER " }
    $bCol  = if ($script:Victory) { [ConsoleColor]::Green } else { [ConsoleColor]::Red }

    [void](Check-SaveHighScore $elapsed)

    [Console]::BackgroundColor = [ConsoleColor]::Black
    [Console]::Clear()

    Draw-Box 14 2 48 20 $bCol ([ConsoleColor]::Black) $title
    $grade = Get-RankGrade $elapsed
    $gCol = switch ($grade) {
        "S+" { [ConsoleColor]::Cyan }
        "S"  { [ConsoleColor]::Yellow }
        "A"  { [ConsoleColor]::Green }
        default { [ConsoleColor]::White }
    }

    Write-At 18 4  ("MODE   : " + $script:Mode) ([ConsoleColor]::Cyan)
    Write-At 48 4  ("RANK: " + $grade) $gCol
    Write-At 18 6  ("SCORE  : " + $script:Score) ([ConsoleColor]::Yellow)
    Write-At 18 7  ("LINES  : " + $script:Lines) ([ConsoleColor]::Green)
    Write-At 18 8  ("LEVEL  : " + $script:Level) ([ConsoleColor]::White)
    Write-At 18 9  ("TIME   : " + (Format-Duration $elapsed) + (" ({0:0.0}s)" -f $elapsed)) ([ConsoleColor]::White)
    $pps = if ($elapsed -gt 0.5) { $script:PiecesPlaced / $elapsed } else { 0 }
    Write-At 18 10 ("SPEED  : {0:0.00} pieces/sec" -f $pps) ([ConsoleColor]::Gray)

    Write-At 18 12 "LINE BREAKDOWN:" ([ConsoleColor]::DarkCyan)
    Write-At 18 13 ("Singles : {0,-5}  Doubles  : {1,-5}" -f $script:Singles, $script:Doubles) ([ConsoleColor]::Gray)
    Write-At 18 14 ("Triples : {0,-5}  Tetrises : {1,-5}" -f $script:Triples, $script:Tetrises) ([ConsoleColor]::Gray)
    Write-At 18 15 ("T-Spins : {0,-5}  Pieces   : {1,-5}" -f $script:TSpinCount, $script:PiecesPlaced) ([ConsoleColor]::Gray)

    $opts = @("Play Again", "Main Menu")
    $sel = 0
    while ($true) {
        for ($i = 0; $i -lt 2; $i++) {
            $fg = if ($i -eq $sel) { [ConsoleColor]::Black } else { [ConsoleColor]::White }
            $bg = if ($i -eq $sel) { [ConsoleColor]::Yellow } else { [ConsoleColor]::Black }
            Write-At (22 + $i * 18) 19 ("  " + $opts[$i] + "  ") $fg $bg
        }
        $k = [Console]::ReadKey($true)
        if ($k.Key -in @([ConsoleKey]::LeftArrow, [ConsoleKey]::RightArrow, [ConsoleKey]::A, [ConsoleKey]::D)) {
            $sel = 1 - $sel
            Play-SFX "MenuMove"
        } elseif ($k.Key -in @([ConsoleKey]::Enter, [ConsoleKey]::Spacebar)) {
            Play-SFX "MenuOk"
            return $(if ($sel -eq 0) { "Restart" } else { "Menu" })
        } elseif ($k.Key -eq [ConsoleKey]::R) {
            return "Restart"
        } elseif ($k.Key -in @([ConsoleKey]::Q, [ConsoleKey]::Escape)) {
            return "Menu"
        }
    }
}

# --- Main Game Loop ---
function Run-Game([string]$mode) {
    while ($true) {
        Init-Game $mode
        $lastDropMs = 0
        $lastTimeSec = -1

        while (-not $script:GameOver) {
            $dirty = $false
            $nowMs = $script:GameWatch.ElapsedMilliseconds

            # Ultra 2-minute countdown check
            if ($script:Mode -eq "Ultra" -and $nowMs -ge 120000) {
                $script:Victory = $true
                $script:GameOver = $true
                break
            }

            while ([Console]::KeyAvailable) {
                $k = [Console]::ReadKey($true)

                if ($k.Key -in @([ConsoleKey]::P, [ConsoleKey]::Escape)) {
                    $action = Show-PauseMenu
                    if ($action -eq "Restart") { break }
                    if ($action -eq "Menu") { return }
                    $nowMs = $script:GameWatch.ElapsedMilliseconds
                    $lastDropMs = $nowMs
                    continue
                }

                switch ($k.Key) {
                    { $_ -in [ConsoleKey]::LeftArrow, [ConsoleKey]::A } {
                        if (-not (Test-Collision $script:CurShape ($script:CurX - 1) $script:CurY)) {
                            $script:CurX--
                            $script:LastWasRotate = $false
                            if ($null -ne $script:LockTimer -and $script:LockResets -lt 15) {
                                $script:LockTimer = $nowMs
                                $script:LockResets++
                            }
                            Play-SFX "Move"
                            $dirty = $true
                        }
                    }
                    { $_ -in [ConsoleKey]::RightArrow, [ConsoleKey]::D } {
                        if (-not (Test-Collision $script:CurShape ($script:CurX + 1) $script:CurY)) {
                            $script:CurX++
                            $script:LastWasRotate = $false
                            if ($null -ne $script:LockTimer -and $script:LockResets -lt 15) {
                                $script:LockTimer = $nowMs
                                $script:LockResets++
                            }
                            Play-SFX "Move"
                            $dirty = $true
                        }
                    }
                    { $_ -in [ConsoleKey]::DownArrow, [ConsoleKey]::S } {
                        if (-not (Test-Collision $script:CurShape $script:CurX ($script:CurY + 1))) {
                            $script:CurY++
                            $script:Score += 1
                            $script:LastWasRotate = $false
                            $script:LockTimer = $null
                            $lastDropMs = $nowMs
                            $dirty = $true
                            Draw-GameSidebar
                        }
                    }
                    { $_ -in [ConsoleKey]::UpArrow, [ConsoleKey]::W, [ConsoleKey]::X } {
                        if (Try-Rotate $true) {
                            if ($null -ne $script:LockTimer -and $script:LockResets -lt 15) {
                                $script:LockTimer = $nowMs
                                $script:LockResets++
                            }
                            $dirty = $true
                        }
                    }
                    [ConsoleKey]::Z {
                        if (Try-Rotate $false) {
                            if ($null -ne $script:LockTimer -and $script:LockResets -lt 15) {
                                $script:LockTimer = $nowMs
                                $script:LockResets++
                            }
                            $dirty = $true
                        }
                    }
                    [ConsoleKey]::C {
                        if ($script:CanHold) {
                            $script:CanHold = $false
                            Play-SFX "Hold"
                            if ($script:HoldIdx -eq -1) {
                                $script:HoldIdx = $script:CurIdx
                                Spawn-Piece
                            } else {
                                $swap = $script:HoldIdx
                                $script:HoldIdx = $script:CurIdx
                                Spawn-Piece $swap
                            }
                            $dirty = $true
                        }
                    }
                    [ConsoleKey]::Spacebar {
                        $dist = 0
                        while (-not (Test-Collision $script:CurShape $script:CurX ($script:CurY + 1))) {
                            $script:CurY++
                            $dist++
                        }
                        $script:Score += ($dist * 2)
                        if ($dist -gt 0) { $script:LastWasRotate = $false }
                        Play-SFX "HardDrop"
                        Lock-ActivePiece
                        if (-not $script:GameOver) {
                            Spawn-Piece
                        }
                        $lastDropMs = $nowMs
                        $dirty = $true
                    }
                }
            }

            if ($action -eq "Restart") {
                $action = $null
                break
            }
            if ($script:GameOver) { break }

            # Gravity & Lock Delay
            $dropInterval = [Math]::Max(65, [int](750 * [Math]::Pow(0.84, ($script:Level - 1))))
            $onFloor = Test-Collision $script:CurShape $script:CurX ($script:CurY + 1)

            if (-not $onFloor) {
                $script:LockTimer = $null
                if (($nowMs - $lastDropMs) -ge $dropInterval) {
                    $lastDropMs = $nowMs
                    $script:CurY++
                    $script:LastWasRotate = $false
                    $dirty = $true
                }
            } else {
                if ($null -eq $script:LockTimer) {
                    $script:LockTimer = $nowMs
                }
                if (($nowMs - $script:LockTimer) -ge $script:Settings.LockDelayMs -or $script:LockResets -ge 15) {
                    Lock-ActivePiece
                    if (-not $script:GameOver) {
                        Spawn-Piece
                    }
                    $lastDropMs = $nowMs
                    $dirty = $true
                }
            }

            $curSec = [int][Math]::Floor($nowMs / 1000)
            if ($curSec -ne $lastTimeSec) {
                $lastTimeSec = $curSec
                Draw-GameTimeAndPPS
                Draw-Callout
            }

            if ($dirty -and -not $script:GameOver) {
                Draw-Board
            }

            Start-Sleep -Milliseconds 12
        }

        if ($script:GameOver) {
            Draw-Board
            Start-Sleep -Milliseconds 350
            $res = Show-GameOverScreen
            if ($res -eq "Menu") { return }
        }
    }
}

# --- Sub-Screens: Mode Select, Settings, High Scores, How To Play ---
function Show-ModeSelect {
    $modes = @(
        @{ Name = "Marathon"; Desc = "Classic endless Tetris. Speed increases every 10 lines." },
        @{ Name = "Sprint";   Desc = "40-Line Time Attack. Clear 40 lines as fast as possible!" },
        @{ Name = "Ultra";    Desc = "2-Minute Score Attack. Rack up points before time runs out!" },
        @{ Name = "Zen";      Desc = "Relaxed endless play. No game over—board resets if topped out." },
        @{ Name = "Back";     Desc = "Return to the Main Menu." }
    )
    $sel = 0

    $draw = {
        [Console]::BackgroundColor = [ConsoleColor]::Black
        [Console]::Clear()
        Draw-Box 8 2 60 20 ([ConsoleColor]::Cyan) ([ConsoleColor]::Black) " SELECT GAME MODE "

        for ($i = 0; $i -lt $modes.Count; $i++) {
            $isSel = ($i -eq $sel)
            $fg = if ($isSel) { [ConsoleColor]::Black } else { [ConsoleColor]::White }
            $bg = if ($isSel) { [ConsoleColor]::Cyan } else { [ConsoleColor]::Black }
            $label = if ($isSel) { " > $($modes[$i].Name.PadRight(18)) " } else { "   $($modes[$i].Name.PadRight(18)) " }
            Write-At 27 (5 + $i * 2) $label $fg $bg
        }

        Draw-Box 12 16 52 4 ([ConsoleColor]::DarkGray) ([ConsoleColor]::Black) " MODE INFO "
        Write-At 14 18 ($modes[$sel].Desc.PadRight(48).Substring(0, 48)) ([ConsoleColor]::Yellow)
        Write-At 20 23 "Up/Down: Navigate   Enter: Select   Esc: Back" ([ConsoleColor]::DarkGray)
    }

    & $draw
    while ($true) {
        $k = [Console]::ReadKey($true)
        switch ($k.Key) {
            { $_ -in [ConsoleKey]::UpArrow, [ConsoleKey]::W } {
                $sel = ($sel + $modes.Count - 1) % $modes.Count
                Play-SFX "MenuMove"
                & $draw
            }
            { $_ -in [ConsoleKey]::DownArrow, [ConsoleKey]::S } {
                $sel = ($sel + 1) % $modes.Count
                Play-SFX "MenuMove"
                & $draw
            }
            { $_ -in [ConsoleKey]::Escape, [ConsoleKey]::Q } {
                return $null
            }
            { $_ -in [ConsoleKey]::Enter, [ConsoleKey]::Spacebar } {
                Play-SFX "MenuOk"
                if ($modes[$sel].Name -eq "Back") { return $null }
                return $modes[$sel].Name
            }
        }
    }
}

function Show-SettingsScreen {
    $styles = @("Solid", "Brackets", "Hash", "Blocks")
    $delays = @(0, 300, 500, 750)
    $sel = 0
    $resetConfirm = $false

    $draw = {
        [Console]::BackgroundColor = [ConsoleColor]::Black
        [Console]::Clear()
        Draw-Box 8 2 60 20 ([ConsoleColor]::Yellow) ([ConsoleColor]::Black) " SETTINGS "

        $rows = @(
            @{ Name = "Starting Level (Marathon)"; Val = "< $($script:Settings.StartLevel) >" },
            @{ Name = "Ghost Piece Preview";       Val = $(if ($script:Settings.GhostPiece) { "< ON >" } else { "< OFF >" }) },
            @{ Name = "Background Grid Dots";      Val = $(if ($script:Settings.ShowGrid)   { "< ON >" } else { "< OFF >" }) },
            @{ Name = "Block Visual Style";        Val = "< $($script:Settings.BlockStyle) >" },
            @{ Name = "Lock Delay (ms)";           Val = $(if ($script:Settings.LockDelayMs -eq 0) { "< OFF >" } else { "< $($script:Settings.LockDelayMs)ms >" }) },
            @{ Name = "Sound Effects (Win)";       Val = $(if ($script:Settings.Sound)      { "< ON >" } else { "< OFF >" }) },
            @{ Name = "Reset All High Scores";     Val = $(if ($resetConfirm) { "[PRESS ENTER TO CONFIRM]" } else { "[CLEAR]" }) },
            @{ Name = "Save & Return";             Val = "" }
        )

        for ($i = 0; $i -lt $rows.Count; $i++) {
            $isSel = ($i -eq $sel)
            $fg = if ($isSel) { [ConsoleColor]::Black } else { [ConsoleColor]::White }
            $bg = if ($isSel) { [ConsoleColor]::Yellow } else { [ConsoleColor]::Black }
            $line = " " + $rows[$i].Name.PadRight(28) + $rows[$i].Val.PadLeft(24) + " "
            Write-At 11 (4 + $i * 2) $line $fg $bg
        }

        # Live Block Preview
        Write-At 12 20 "Preview:" ([ConsoleColor]::DarkCyan)
        for ($p = 1; $p -le 7; $p++) {
            Draw-Block (22 + ($p - 1) * 3) 20 $p
        }
        Draw-GhostBlock 44 20
        Write-At 47 20 "(Ghost)" ([ConsoleColor]::DarkGray)

        Write-At 14 23 "Up/Down: Select   Left/Right: Change   Esc: Back" ([ConsoleColor]::DarkGray)
    }

    & $draw
    while ($true) {
        $k = [Console]::ReadKey($true)
        $dir = 0
        if ($k.Key -in @([ConsoleKey]::LeftArrow, [ConsoleKey]::A))  { $dir = -1 }
        if ($k.Key -in @([ConsoleKey]::RightArrow, [ConsoleKey]::D)) { $dir = 1 }

        switch ($k.Key) {
            { $_ -in [ConsoleKey]::UpArrow, [ConsoleKey]::W } {
                $sel = ($sel + 7) % 8
                $resetConfirm = $false
                Play-SFX "MenuMove"
                & $draw
            }
            { $_ -in [ConsoleKey]::DownArrow, [ConsoleKey]::S } {
                $sel = ($sel + 1) % 8
                $resetConfirm = $false
                Play-SFX "MenuMove"
                & $draw
            }
            { $_ -in [ConsoleKey]::Escape, [ConsoleKey]::Q } {
                Save-Settings
                return
            }
            default {
                if ($dir -ne 0 -or $k.Key -in @([ConsoleKey]::Enter, [ConsoleKey]::Spacebar)) {
                    $step = if ($dir -eq -1) { -1 } else { 1 }
                    switch ($sel) {
                        0 {
                            $lvl = $script:Settings.StartLevel + $step
                            if ($lvl -lt 1) { $lvl = 15 } elseif ($lvl -gt 15) { $lvl = 1 }
                            $script:Settings.StartLevel = $lvl
                            Play-SFX "MenuMove"
                        }
                        1 { $script:Settings.GhostPiece = -not $script:Settings.GhostPiece; Play-SFX "MenuMove" }
                        2 { $script:Settings.ShowGrid   = -not $script:Settings.ShowGrid;   Play-SFX "MenuMove" }
                        3 {
                            $idx = [Array]::IndexOf($styles, $script:Settings.BlockStyle)
                            $idx = ($idx + $styles.Count + $step) % $styles.Count
                            $script:Settings.BlockStyle = $styles[$idx]
                            Play-SFX "MenuMove"
                        }
                        4 {
                            $idx = [Array]::IndexOf($delays, [int]$script:Settings.LockDelayMs)
                            if ($idx -lt 0) { $idx = 2 }
                            $idx = ($idx + $delays.Count + $step) % $delays.Count
                            $script:Settings.LockDelayMs = $delays[$idx]
                            Play-SFX "MenuMove"
                        }
                        5 { $script:Settings.Sound = -not $script:Settings.Sound; Play-SFX "MenuMove" }
                        6 {
                            if ($k.Key -in @([ConsoleKey]::Enter, [ConsoleKey]::Spacebar)) {
                                if (-not $resetConfirm) {
                                    $resetConfirm = $true
                                } else {
                                    $script:HighScores = @{ Marathon = @(); Sprint = @(); Ultra = @() }
                                    Save-HighScores
                                    $resetConfirm = $false
                                    Play-SFX "MenuOk"
                                }
                            }
                        }
                        7 {
                            if ($k.Key -in @([ConsoleKey]::Enter, [ConsoleKey]::Spacebar)) {
                                Save-Settings
                                Play-SFX "MenuOk"
                                return
                            }
                        }
                    }
                    & $draw
                }
            }
        }
    }
}

function Show-HighScoresScreen {
    $tabs = @("Marathon", "Sprint", "Ultra")
    $tabIdx = 0

    $draw = {
        [Console]::BackgroundColor = [ConsoleColor]::Black
        [Console]::Clear()
        Draw-Box 6 2 64 20 ([ConsoleColor]::Green) ([ConsoleColor]::Black) " HIGH SCORES LEADERBOARD "

        for ($t = 0; $t -lt 3; $t++) {
            $fg = if ($t -eq $tabIdx) { [ConsoleColor]::Black } else { [ConsoleColor]::Gray }
            $bg = if ($t -eq $tabIdx) { [ConsoleColor]::Green } else { [ConsoleColor]::Black }
            Write-At (15 + $t * 16) 4 ("  " + $tabs[$t].PadRight(10) + "  ") $fg $bg
        }

        $mode = $tabs[$tabIdx]
        Write-At 9 6 ("{0,-4} {1,-6} {2,10} {3,8} {4,7} {5,10} {6,12}" -f "#", "NAME", "SCORE", "LINES", "LVL", "TIME", "DATE") ([ConsoleColor]::Cyan)
        Write-At 9 7 ("-" * 58) ([ConsoleColor]::DarkGray)

        $list = @($script:HighScores[$mode])
        if ($list.Count -eq 0) {
            Write-At 24 12 "No scores recorded yet for $mode!" ([ConsoleColor]::DarkGray)
        } else {
            for ($i = 0; $i -lt [Math]::Min(10, $list.Count); $i++) {
                $e = $list[$i]
                $fg = switch ($i) { 0 { [ConsoleColor]::Yellow } 1 { [ConsoleColor]::White } 2 { [ConsoleColor]::DarkYellow } default { [ConsoleColor]::Gray } }
                $rowStr = "{0,-4} {1,-6} {2,10} {3,8} {4,7} {5,10} {6,12}" -f ($i + 1), $e.Name, $e.Score, $e.Lines, $e.Level, ("{0:0.0}s" -f $e.TimeSec), $e.Date
                Write-At 9 (8 + $i) $rowStr $fg
            }
        }
        Write-At 18 23 "Left/Right: Switch Mode   Esc / Enter: Back" ([ConsoleColor]::DarkGray)
    }

    & $draw
    while ($true) {
        $k = [Console]::ReadKey($true)
        if ($k.Key -in @([ConsoleKey]::LeftArrow, [ConsoleKey]::A)) {
            $tabIdx = ($tabIdx + 2) % 3
            Play-SFX "MenuMove"
            & $draw
        } elseif ($k.Key -in @([ConsoleKey]::RightArrow, [ConsoleKey]::D)) {
            $tabIdx = ($tabIdx + 1) % 3
            Play-SFX "MenuMove"
            & $draw
        } elseif ($k.Key -in @([ConsoleKey]::Escape, [ConsoleKey]::Enter, [ConsoleKey]::Spacebar, [ConsoleKey]::Q)) {
            Play-SFX "MenuOk"
            return
        }
    }
}

function Show-HowToPlayScreen {
    [Console]::BackgroundColor = [ConsoleColor]::Black
    [Console]::Clear()
    Draw-Box 6 2 64 20 ([ConsoleColor]::Magenta) ([ConsoleColor]::Black) " HOW TO PLAY "

    Write-At 9 4  "CONTROLS" ([ConsoleColor]::Cyan)
    Write-At 9 5  "  Left / Right (or A / D)  : Move piece horizontally" ([ConsoleColor]::White)
    Write-At 9 6  "  Up / W / X               : Rotate Clockwise (SRS)" ([ConsoleColor]::White)
    Write-At 9 7  "  Z                        : Rotate Counter-Clockwise" ([ConsoleColor]::White)
    Write-At 9 8  "  Down (or S)              : Soft Drop (+1 pt/row)" ([ConsoleColor]::White)
    Write-At 9 9  "  Spacebar                 : Hard Drop (+2 pts/row)" ([ConsoleColor]::White)
    Write-At 9 10 "  C                        : Hold / Swap current piece" ([ConsoleColor]::White)
    Write-At 9 11 "  P / Esc                  : Open Pause Menu" ([ConsoleColor]::White)

    Write-At 9 13 "PRO TECHNIQUES & SCORING" ([ConsoleColor]::Yellow)
    Write-At 9 14 "  * TETRIS (4 lines)       : 800 x Level" ([ConsoleColor]::Gray)
    Write-At 9 15 "  * T-SPINS                : Up to 1600 x Level!" ([ConsoleColor]::Gray)
    Write-At 9 16 "  * BACK-TO-BACK           : x1.5 bonus for consecutive" ([ConsoleColor]::Gray)
    Write-At 9 17 "                             Tetrises or T-Spins!" ([ConsoleColor]::Gray)
    Write-At 9 18 "  * COMBOS                 : +50 x Combo x Level per line" ([ConsoleColor]::Gray)
    Write-At 9 19 "  * LOCK DELAY             : Slide/rotate briefly on floor" ([ConsoleColor]::Gray)

    Write-At 24 23 "Press any key to return..." ([ConsoleColor]::DarkGray)
    [void][Console]::ReadKey($true)
    Play-SFX "MenuOk"
}

# --- Homepage / Main Menu (with Animated Falling Mini-Blocks) ---
function Show-MainMenu {
    $menuItems = @("Play Game", "High Scores", "Settings", "How to Play", "Quit")
    $sel = 0

    $logoLines = @(
        "TTTTTT  EEEEEE  TTTTTT  RRRRR   IIIIII   SSSSS",
        "  TT    EE        TT    RR  RR    II    SS    ",
        "  TT    EEEE      TT    RRRRR     II     SSSS ",
        "  TT    EE        TT    RR  RR    II        SS",
        "  TT    EEEEEE    TT    RR  RR  IIIIII  SSSSS "
    )
    $letterCols = @(
        [ConsoleColor]::Red,        # T (0..5)
        [ConsoleColor]::DarkYellow, # E (8..13)
        [ConsoleColor]::Yellow,     # T (16..21)
        [ConsoleColor]::Green,      # R (24..29)
        [ConsoleColor]::Cyan,       # I (32..37)
        [ConsoleColor]::Magenta     # S (40..45)
    )

    # Background falling particles in side margins (X=2..14 and X=62..73)
    $particles = @()
    for ($i = 0; $i -lt 10; $i++) {
        $px = if ($i -lt 5) { 2 + ($i * 2) } else { 62 + (($i - 5) * 2) }
        $particles += @{
            X   = $px
            Y   = (Get-Random -Minimum 1 -Maximum 23)
            Col = (Get-Random -Minimum 1 -Maximum 8)
        }
    }

    $drawStaticMenu = {
        [Console]::BackgroundColor = [ConsoleColor]::Black
        [Console]::Clear()

        # Colorful TETRIS Banner (centered at X=15, Y=2)
        for ($r = 0; $r -lt $logoLines.Count; $r++) {
            $line = $logoLines[$r]
            for ($L = 0; $L -lt 6; $L++) {
                $start = $L * 8
                $seg = $line.Substring($start, 6)
                Write-At (15 + $start) (2 + $r) $seg $letterCols[$L] ([ConsoleColor]::Black)
            }
        }
        Write-At 23 8 "A R C A D E   E D I T I O N" ([ConsoleColor]::DarkCyan)

        Draw-Box 24 10 28 11 ([ConsoleColor]::White) ([ConsoleColor]::Black) " MAIN MENU "
        Write-At 15 23 "Up/Down: Navigate   Enter: Select   Q: Quit" ([ConsoleColor]::DarkGray)
    }

    $drawMenuOptions = {
        for ($i = 0; $i -lt $menuItems.Count; $i++) {
            $isSel = ($i -eq $sel)
            $fg = if ($isSel) { [ConsoleColor]::Black } else { [ConsoleColor]::White }
            $bg = if ($isSel) { [ConsoleColor]::Yellow } else { [ConsoleColor]::Black }
            $txt = if ($isSel) { "  > $($menuItems[$i].PadRight(18))  " } else { "    $($menuItems[$i].PadRight(18))  " }
            Write-At 26 (12 + $i) $txt $fg $bg
        }
        Write-At 26 18 ("Style: $($script:Settings.BlockStyle)").PadRight(24) ([ConsoleColor]::DarkGray)
        $sndStr = if ($script:Settings.Sound) { "Sound: ON " } else { "Sound: OFF" }
        Write-At 26 19 $sndStr.PadRight(24) ([ConsoleColor]::DarkGray)
    }

    & $drawStaticMenu
    & $drawMenuOptions
    $animWatch = [System.Diagnostics.Stopwatch]::StartNew()
    $lastAnim = 0

    while ($true) {
        if (($animWatch.ElapsedMilliseconds - $lastAnim) -ge 160) {
            $lastAnim = $animWatch.ElapsedMilliseconds
            foreach ($p in $particles) {
                Write-At $p.X $p.Y "  " ([ConsoleColor]::Black) ([ConsoleColor]::Black)
                $p.Y++
                if ($p.Y -ge 23) {
                    $p.Y = 1
                    $p.Col = Get-Random -Minimum 1 -Maximum 8
                }
                Draw-Block $p.X $p.Y $p.Col
            }
        }

        if ([Console]::KeyAvailable) {
            $k = [Console]::ReadKey($true)
            switch ($k.Key) {
                { $_ -in [ConsoleKey]::UpArrow, [ConsoleKey]::W } {
                    $sel = ($sel + $menuItems.Count - 1) % $menuItems.Count
                    Play-SFX "MenuMove"
                    & $drawMenuOptions
                }
                { $_ -in [ConsoleKey]::DownArrow, [ConsoleKey]::S } {
                    $sel = ($sel + 1) % $menuItems.Count
                    Play-SFX "MenuMove"
                    & $drawMenuOptions
                }
                { $_ -in [ConsoleKey]::Q, [ConsoleKey]::Escape } {
                    return "Quit"
                }
                { $_ -in [ConsoleKey]::Enter, [ConsoleKey]::Spacebar } {
                    Play-SFX "MenuOk"
                    return $menuItems[$sel]
                }
            }
        }
        Start-Sleep -Milliseconds 15
    }
}

# --- Application Entry Point ---
$origFg = [Console]::ForegroundColor
$origBg = [Console]::BackgroundColor
$origCursor = [Console]::CursorVisible

try {
    [Console]::CursorVisible = $false
    while ($true) {
        $choice = Show-MainMenu
        switch ($choice) {
            "Play Game" {
                $mode = Show-ModeSelect
                if ($null -ne $mode) {
                    Run-Game $mode
                }
            }
            "High Scores" { Show-HighScoresScreen }
            "Settings"    { Show-SettingsScreen }
            "How to Play" { Show-HowToPlayScreen }
            "Quit"        { return }
        }
    }
}
finally {
    $script:SoundState.Stop = $true
    if ($null -ne $script:SoundPS) { try { $script:SoundPS.Stop(); $script:SoundPS.Dispose() } catch {} }
    if ($null -ne $script:SoundRS) { try { $script:SoundRS.Close(); $script:SoundRS.Dispose() } catch {} }
    [Console]::ForegroundColor = $origFg
    [Console]::BackgroundColor = $origBg
    [Console]::CursorVisible = $origCursor
    [Console]::Clear()
}
