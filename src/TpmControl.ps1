param(
    [switch]$Preview,
    [switch]$Hold,
    [ValidateSet('main', 'report', 'dialog')][string]$Screen = 'main'
)

<#
    TPM Control - turn the TPM on or off from inside Windows.

    For PCs whose BIOS/UEFI setup has no TPM switch. Windows does not allow the TPM
    device to be disabled ("Not supported"), so TPM Control stops the TPM driver
    (tpm.sys) from loading at startup. "Turn TPM on" restores the Windows default.

    The tool detects the PC (brand, model, CPU, firmware, Windows, TPM type) and runs
    compatibility checks before it changes anything.

    -Preview  draw the main screen once, without admin rights or changes (for testing)
    -Hold     with -Preview, keep that screen open until a key is pressed
    -Screen   with -Preview -Hold: main (default), report or dialog

    This file must stay UTF-8 *with BOM* so Windows PowerShell 5.1 reads the
    box-drawing characters correctly.
#>

$AppName    = 'TPM Control'
$AppVersion = '3.0.0'

# ================================================================== admin ===
$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $Preview -and -not $IsAdmin) {
    Start-Process powershell.exe "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit
}

# ================================================================== theme ===
$E = [char]27
function Rgb([int]$r, [int]$g, [int]$b) { "$E[38;2;$r;$g;${b}m" }
function Bg([int]$r, [int]$g, [int]$b)  { "$E[48;2;$r;$g;${b}m" }

$BGC    = Bg 11 13 19                 # window background
$RST    = "$E[0m$BGC"                 # reset, keeping the dark background
$BOLD   = "$E[1m"
$NOBOLD = "$E[22m"
$FG     = Rgb 226 232 240             # main text
$MUTED  = Rgb 100 116 139             # secondary text
$FAINT  = Rgb 71 85 105               # disabled text
$LINE   = Rgb 51 65 85                # panel borders
$ACC    = Rgb 56 189 248              # accent
$GOOD   = Rgb 34 197 94
$BAD    = Rgb 239 68 68
$WARN   = Rgb 245 158 11
$BARBG  = Bg 22 28 40                 # header / footer bar
$KEYBG  = Bg 51 65 85                 # key hints and idle buttons
$SELBG  = Bg 14 44 66                 # selected menu row
$SHADOW = Bg 4 5 9                    # dialog drop shadow
$TRACK  = Rgb 30 41 59                # empty part of progress bars
$PILL_GOOD = (Bg 21 94 50)  + (Rgb 220 252 231)
$PILL_BAD  = (Bg 127 29 29) + (Rgb 254 226 226)
$PILL_WARN = (Bg 120 53 15) + (Rgb 254 243 199)
$BTN_ACC   = (Bg 2 132 199) + (Rgb 255 255 255)
$BTN_BAD   = (Bg 185 28 28) + (Rgb 255 255 255)
$G1 = @(56, 189, 248); $G2 = @(167, 139, 250)   # logo gradient

# ================================================================== layout ===
$WinCols = 100; $WinRows = 30         # window size the tool asks for
$CW      = 96                         # content width (2-column margin each side)
$HalfW   = 47                         # each side-by-side panel, borders included
$CardW   = 76                         # dialogs, progress and start-up cards
$DriverKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\TPM'

$script:Cols = $WinCols; $script:Rows = $WinRows
$script:Msg = 'Ready.'; $script:MsgCol = $MUTED
$script:OrigInMode = $null
$script:Sys = @{}
$script:Checks = @()

# ================================================================== native helpers ===
try {
    Add-Type -Namespace TpmCtrl -Name Native -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int h);
[DllImport("kernel32.dll")] public static extern bool GetConsoleMode(IntPtr h, out uint m);
[DllImport("kernel32.dll")] public static extern bool SetConsoleMode(IntPtr h, uint m);
[DllImport("kernel32.dll")] public static extern bool GetFirmwareType(out uint t);
'@
} catch { }

# ================================================================== drawing helpers ===
function Get-VLen([string]$s) { ($s -replace "$E\[[0-9;]*m", '').Length }
function Get-Fit([string]$s, [int]$max) { if ($s.Length -gt $max) { $s.Substring(0, $max - 3) + '...' } else { $s } }
function Get-Padded([string]$s, [int]$width) { $s + (' ' * [Math]::Max($width - (Get-VLen $s), 0)) }

function Get-Gradient([string]$text) {
    $sb = New-Object System.Text.StringBuilder
    $n = [Math]::Max($text.Length - 1, 1)
    for ($i = 0; $i -lt $text.Length; $i++) {
        $t = $i / $n
        $r = [int]($G1[0] + ($G2[0] - $G1[0]) * $t)
        $g = [int]($G1[1] + ($G2[1] - $G1[1]) * $t)
        $b = [int]($G1[2] + ($G2[2] - $G1[2]) * $t)
        [void]$sb.Append((Rgb $r $g $b)).Append($text[$i])
    }
    [void]$sb.Append($RST)
    $sb.ToString()
}

function Get-BarLine([string]$left, [string]$right, [int]$width) {
    $pad = [Math]::Max($width - (Get-VLen $left) - (Get-VLen $right), 1)
    "$BARBG$left" + (' ' * $pad) + "$right$RST"
}

function Get-KeyHint([string]$key, [string]$label) { "$KEYBG$FG $key $BARBG$MUTED $label   " }

# A bordered panel as a list of lines. Rows are padded to the inner width.
function Get-Panel([string]$title, [string[]]$rows, [int]$width, [string]$col = $LINE) {
    $inner = $width - 2
    $out = New-Object 'System.Collections.Generic.List[string]'
    $out.Add("$col┌─ $FG$BOLD$title$NOBOLD $col" + ('─' * [Math]::Max($inner - $title.Length - 3, 0)) + "┐$RST")
    foreach ($r in $rows) { $out.Add("$col│$RST" + (Get-Padded "$r$RST" $inner) + "$col│$RST") }
    $out.Add("$col└" + ('─' * $inner) + "┘$RST")
    return , $out
}

function Get-KV([string]$key, [string]$value) { "  $MUTED$($key.PadRight(11))$RST$value" }

function Get-Meter([double]$pct, [int]$width, [string]$col) {
    $f = [Math]::Min([int][Math]::Round($width * $pct / 100), $width)
    $col + ('█' * $f) + $TRACK + ('█' * ($width - $f)) + $RST
}

function Get-Margin([int]$width) { ' ' * [Math]::Max([int](($script:Cols - $width) / 2), 0) }

# Centre a panel and give it a drop shadow (right edge and bottom).
function Add-Card($L, $panel) {
    $w = Get-VLen $panel[0]
    $m = Get-Margin ($w + 2)
    for ($i = 0; $i -lt $panel.Count; $i++) {
        $sh = if ($i -eq 0) { '  ' } else { "$SHADOW  $RST" }   # (PowerShell names ignore case: don't call this $shadow)
        $L.Add("$m$($panel[$i])$sh")
    }
    $L.Add("$m  $SHADOW" + (' ' * $w) + $RST)
}

function Update-Size {
    try {
        $s = $Host.UI.RawUI.WindowSize
        if ($s.Width -gt 0) { $script:Cols = [Math]::Max($s.Width, $WinCols); $script:Rows = [Math]::Max($s.Height, $WinRows) }
    } catch { }
}

function New-Frame {
    Update-Size
    $L = New-Object 'System.Collections.Generic.List[string]'
    $device = if ($script:Sys.DeviceName) { $script:Sys.DeviceName } else { 'Detecting device...' }
    $L.Add((Get-BarLine " $ACC$BOLD▌$NOBOLD $FG$BOLD$($AppName.ToUpper())$NOBOLD" "$MUTED$(Get-Fit $device 50)  " ($script:Cols - 1)))
    $L.Add('')
    $L.Add('  ' + (Get-Gradient '▀█▀ █▀█ █▀▄▀█') + "   $FG${BOLD}Trusted Platform Module$RST")
    $L.Add('  ' + (Get-Gradient ' █  █▀▀ █ ▀ █') + "   ${MUTED}Turn the TPM on or off without the BIOS$RST")
    $L.Add('')
    return , $L
}

function Write-Frame($L, [string]$footer) {
    Update-Size
    while ($L.Count -lt $script:Rows - 1) { $L.Add('') }
    $mode  = if ($Preview) { 'Preview' } elseif ($IsAdmin) { 'Administrator' } else { 'Standard user' }
    $right = "$MUTED$mode  ·  v$AppVersion  "
    $out = "$E[H$BGC" + ($L -join "$E[K`r`n") + "$E[K`r`n" + (Get-BarLine $footer $right ($script:Cols - 1)) + "$E[K"
    [Console]::Write($out)
}

function Set-Msg([string]$text, [string]$col) { $script:Msg = $text; $script:MsgCol = $col }

# ================================================================== device detection ===
function Get-BrandName([string]$maker) {
    switch -Regex ($maker) {
        'ASUS'              { return 'ASUS' }
        'Lenovo'            { return 'Lenovo' }
        'Alienware'         { return 'Alienware' }
        'Dell'              { return 'Dell' }
        'Hewlett|^HP\b'     { return 'HP' }
        'Micro-Star|^MSI'   { return 'MSI' }
        'Acer'              { return 'Acer' }
        'GIGABYTE|AORUS'    { return 'Gigabyte' }
        'Microsoft'         { return 'Microsoft' }
        'Samsung'           { return 'Samsung' }
        'Razer'             { return 'Razer' }
        'Apple'             { return 'Apple' }
        'Huawei'            { return 'Huawei' }
        'Framework'         { return 'Framework' }
        'LG Electronics'    { return 'LG' }
        'Toshiba|Dynabook'  { return 'Dynabook' }
        'Fujitsu'           { return 'Fujitsu' }
        'ASRock'            { return 'ASRock' }
        'VMware'            { return 'VMware' }
        'innotek|Oracle'    { return 'VirtualBox' }
        'QEMU'              { return 'QEMU' }
    }
    $clean = ($maker -replace '(?i)\b(inc|corporation|corp|co|ltd|limited|computer|international|technology|technologies)\b\.?', '') -replace '[\s,\.]+$', ''
    $clean = ($clean -replace '\s+', ' ').Trim()
    if ($clean) { return $clean } else { return 'Unknown' }
}

function Update-SysInfo {
    $cs   = Get-CimInstance Win32_ComputerSystem        -ErrorAction SilentlyContinue
    $prod = Get-CimInstance Win32_ComputerSystemProduct -ErrorAction SilentlyContinue
    $os   = Get-CimInstance Win32_OperatingSystem       -ErrorAction SilentlyContinue
    $bios = Get-CimInstance Win32_BIOS                  -ErrorAction SilentlyContinue
    $cpu  = Get-CimInstance Win32_Processor             -ErrorAction SilentlyContinue | Select-Object -First 1

    # --- brand and model ---
    $maker = if ($cs) { "$($cs.Manufacturer)" } else { '' }
    $model = if ($cs) { "$($cs.Model)" } else { '' }
    $generic = 'System Product Name|To be filled|Default string|System manufacturer|^\s*$|^O\.E\.M\.?$'
    $custom = $false
    if ($model -match $generic -or $maker -match $generic) {
        # Self-built desktops: the motherboard says more than the PC does.
        $board = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue
        if ($board) { $maker = "$($board.Manufacturer)"; $model = "$($board.Product)"; $custom = $true }
    }
    $brand = Get-BrandName $maker
    if ($brand -eq 'Lenovo' -and $prod -and $prod.Version -and $prod.Version -notmatch $generic) { $model = "$($prod.Version)" }
    $model = ($model -replace '_\S+$', '').Trim()                 # "TUF F17 FX706HEB_FX706HEB" -> "... FX706HEB"
    if (-not $model) { $model = 'Unknown model' }
    if ($custom) { $model = "$model (custom PC)" }
    $script:Sys.Brand = $brand
    $script:Sys.Model = $model
    $script:Sys.DeviceName = if ($model -like "$brand*") { $model } else { "$brand $model" }

    # --- type ---
    $isVm = ("$maker $model") -match 'VMware|VirtualBox|innotek|QEMU|KVM|Xen|Parallels|Virtual Machine|Hyper-V'
    $script:Sys.IsVM = $isVm
    $script:Sys.Type = if ($isVm) { 'Virtual machine' } else {
        switch ([int]$cs.PCSystemType) { 1 { 'Desktop' } 2 { 'Laptop' } 3 { 'Workstation' } 8 { 'Tablet' } { $_ -in 4, 5, 7 } { 'Server' } default { 'PC' } }
    }
    $script:Sys.Domain = [bool]($cs -and $cs.PartOfDomain)

    # --- processor ---
    $cpuName = if ($cpu) { "$($cpu.Name)" } else { 'Unknown processor' }
    $script:Sys.Cpu = (($cpuName -replace '\(R\)|\(TM\)|CPU', '' -replace '\s*@.*$', '') -replace '\s+', ' ').Trim()
    $script:Sys.CpuVendor = switch -Regex ("$($cpu.Manufacturer) $cpuName") {
        'Intel'               { 'Intel'; break }
        'AMD|AuthenticAMD'    { 'AMD'; break }
        'Qualcomm|Snapdragon' { 'Qualcomm'; break }
        default               { 'Other' }
    }

    # --- firmware ---
    $fw = [uint32]0; $fwName = 'Unknown'
    try { if ([TpmCtrl.Native]::GetFirmwareType([ref]$fw)) { $fwName = switch ($fw) { 1 { 'Legacy BIOS' } 2 { 'UEFI' } default { 'Unknown' } } } } catch { }
    $sb = $null
    try { $sb = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -Name UEFISecureBootEnabled -ErrorAction Stop).UEFISecureBootEnabled } catch { }
    $sbText = if ($sb -eq 1) { 'Secure Boot on' } elseif ($sb -eq 0) { 'Secure Boot off' } else { $null }
    $script:Sys.Firmware = (@($fwName, $sbText) | Where-Object { $_ }) -join '  ·  '
    $script:Sys.Bios = if ($bios -and $bios.SMBIOSBIOSVersion) { "$($bios.SMBIOSBIOSVersion)" } else { 'Unknown' }

    # --- Windows ---
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $caption = if ($os) { ("$($os.Caption)" -replace '^Microsoft\s+', '').Trim() } else { 'Windows' }
    $build = if ($cv) { "$($cv.CurrentBuild)" + $(if ($null -ne $cv.UBR) { ".$($cv.UBR)" }) } else { "$($os.BuildNumber)" }
    $script:Sys.Build = [int]("0" + ($build -split '\.')[0])
    $script:Sys.BuildText = $build
    $script:Sys.Windows = (@($caption, $cv.DisplayVersion) | Where-Object { $_ }) -join ' '
}

# TPM manufacturer ID -> provider name and kind
$TpmMakers = @{
    'INTC' = @('Intel PTT', 'Firmware TPM')
    'AMD'  = @('AMD fTPM', 'Firmware TPM')
    'MSFT' = @('Microsoft Pluton', 'Firmware / virtual TPM')
    'QCOM' = @('Qualcomm', 'Firmware TPM')
    'IFX'  = @('Infineon', 'Discrete chip')
    'NTC'  = @('Nuvoton', 'Discrete chip')
    'NTZ'  = @('Nationz', 'Discrete chip')
    'STM'  = @('STMicroelectronics', 'Discrete chip')
    'ATML' = @('Atmel', 'Discrete chip')
    'BRCM' = @('Broadcom', 'Discrete chip')
    'ROCC' = @('Rockchip', 'Firmware TPM')
    'GOOG' = @('Google', 'Discrete chip')
}

function Update-TpmInfo {
    # Exact details need admin rights and a running TPM; otherwise make a best guess.
    $t = $null
    try { $t = Get-CimInstance -Namespace 'root/cimv2/Security/MicrosoftTpm' -ClassName Win32_Tpm -ErrorAction Stop | Select-Object -First 1 } catch { }
    if ($t -and $t.ManufacturerIdTxt) {
        $id = "$($t.ManufacturerIdTxt)".Trim()
        if ($TpmMakers.ContainsKey($id)) { $script:Sys.TpmProvider = $TpmMakers[$id][0]; $script:Sys.TpmForm = $TpmMakers[$id][1] }
        else { $script:Sys.TpmProvider = $id; $script:Sys.TpmForm = 'TPM' }
        $script:Sys.TpmGuess = $false
        $script:Sys.TpmVer = ("$($t.SpecVersion)" -split ',')[0].Trim()
        return
    }
    $script:Sys.TpmGuess = $true
    switch ($script:Sys.CpuVendor) {
        'Intel'    { $script:Sys.TpmProvider = 'Intel PTT';  $script:Sys.TpmForm = 'Firmware TPM' }
        'AMD'      { $script:Sys.TpmProvider = 'AMD fTPM';   $script:Sys.TpmForm = 'Firmware TPM' }
        'Qualcomm' { $script:Sys.TpmProvider = 'Qualcomm';   $script:Sys.TpmForm = 'Firmware TPM' }
        default    { $script:Sys.TpmProvider = 'Unknown';    $script:Sys.TpmForm = 'TPM' }
    }
    $script:Sys.TpmVer = if (-not $script:TpmDev) { 'Unknown' }
                         elseif ($script:TpmDev.InstanceId -match 'MSFT0101') { '2.0' }
                         elseif ($script:TpmDev.InstanceId -match 'PNP0C31') { '1.2' }
                         else { 'Unknown' }
}

function Update-TpmState {
    $script:DriverStart = $null
    try { $script:DriverStart = (Get-ItemProperty -Path $DriverKey -Name Start -ErrorAction Stop).Start } catch { }
    # Match on the hardware ID too, so non-English Windows (other device names) works.
    $script:TpmDev = Get-PnpDevice -Class SecurityDevices -ErrorAction SilentlyContinue |
                     Where-Object { $_.InstanceId -match 'MSFT0101|PNP0C31' -or $_.FriendlyName -like '*Trusted Platform Module*' } |
                     Select-Object -First 1
    $script:DevDisabled = [bool]($script:TpmDev -and $script:TpmDev.ConfigManagerErrorCode -eq 22)
    $script:Running     = [bool]($script:TpmDev -and $script:TpmDev.Status -eq 'OK')
    $script:SetOff      = ($script:DriverStart -eq 4) -or $script:DevDisabled
}

function Update-Encryption {
    $script:Vol = $null
    try { $script:Vol = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop } catch { }
    if (-not $script:Vol)                                  { $script:EncState = 'unknown' }
    elseif ($script:Vol.VolumeStatus -eq 'FullyDecrypted') { $script:EncState = 'off' }
    else                                                   { $script:EncState = 'on' }
}

# Each check: Name, State (pass | warn | fail | info), Detail
function Update-Compat {
    $c = @()
    $c += if ($script:Sys.Build -ge 10240) { @{ Name = 'Windows 10 or 11'; State = 'pass'; Detail = "$($script:Sys.Windows), build $($script:Sys.BuildText)" } }
          else { @{ Name = 'Windows 10 or 11'; State = 'fail'; Detail = 'Needs Windows 10 or newer' } }
    $c += if ($IsAdmin) { @{ Name = 'Administrator rights'; State = 'pass'; Detail = 'Running as administrator' } }
          elseif ($Preview) { @{ Name = 'Administrator rights'; State = 'info'; Detail = 'Preview mode - not needed' } }
          else { @{ Name = 'Administrator rights'; State = 'fail'; Detail = 'Start the tool with TPM Control.bat' } }
    $c += if ($script:TpmDev) { @{ Name = 'TPM found'; State = 'pass'; Detail = "TPM $($script:Sys.TpmVer)  ·  $($script:TpmDev.InstanceId)" } }
          else { @{ Name = 'TPM found'; State = 'fail'; Detail = 'No TPM - it may already be off in the BIOS' } }
    $c += if ($null -ne $script:DriverStart) { @{ Name = 'TPM driver setting'; State = 'pass'; Detail = 'Found in the registry' } }
          else { @{ Name = 'TPM driver setting'; State = 'fail'; Detail = 'Missing - this Windows install is not supported' } }
    $c += switch ($script:EncState) {
        'off'   { @{ Name = 'Drive encryption'; State = 'pass'; Detail = 'Not encrypted' } }
        'on'    { @{ Name = 'Drive encryption'; State = 'warn'; Detail = 'On - the tool will offer to decrypt first' } }
        default { @{ Name = 'Drive encryption'; State = $(if ($Preview) { 'info' } else { 'warn' }); Detail = 'Unknown - check it before turning the TPM off' } }
    }
    $c += if ($script:Sys.Domain) { @{ Name = 'Personal PC'; State = 'warn'; Detail = 'Work/school PC - your IT may require the TPM' } }
          else { @{ Name = 'Personal PC'; State = 'pass'; Detail = 'Not joined to a work domain' } }
    $c += if ($script:Sys.IsVM) { @{ Name = 'Physical PC'; State = 'warn'; Detail = 'Virtual machine - better to use its own TPM setting' } }
          else { @{ Name = 'Physical PC'; State = 'pass'; Detail = $script:Sys.Type } }
    $script:Checks = $c
}

function Get-CompatSummary {
    $fail = @($script:Checks | Where-Object { $_.State -eq 'fail' }).Count
    $warn = @($script:Checks | Where-Object { $_.State -eq 'warn' }).Count
    $pass = @($script:Checks | Where-Object { $_.State -eq 'pass' }).Count
    if ($fail) { return @{ Ok = $false; Col = $BAD; Short = "$fail failed"; Text = "Not compatible  ·  $fail check(s) failed" } }
    $short = "$pass passed" + $(if ($warn) { ", $warn warning(s)" } else { '' })
    return @{ Ok = $true; Col = $(if ($warn) { $WARN } else { $GOOD }); Short = $short; Text = "Compatible  ·  $short" }
}

function Get-StateView {
    if ($null -eq $script:TpmDev)                 { return @{ Pill = "$PILL_BAD$BOLD NOT FOUND $RST";          Note = 'No TPM visible to Windows' } }
    if ($script:SetOff -and -not $script:Running) { return @{ Pill = "$PILL_BAD$BOLD OFF $RST";                Note = 'Hidden from Windows and apps' } }
    if ($script:SetOff)                           { return @{ Pill = "$PILL_WARN$BOLD OFF AFTER RESTART $RST"; Note = 'Restart to finish turning off' } }
    if (-not $script:Running)                     { return @{ Pill = "$PILL_WARN$BOLD ON AFTER RESTART $RST";  Note = 'Restart to finish turning on' } }
    return @{ Pill = "$PILL_GOOD$BOLD ON $RST"; Note = 'Available to Windows and apps' }
}

function Update-All { Update-TpmState; Update-TpmInfo; Update-Encryption; Update-Compat }

# ================================================================== screens ===
$Items = @(
    @{ Name = 'Turn TPM off';  Desc = 'Stop Windows and apps from using the TPM'; Key = '1'; Change = $true }
    @{ Name = 'Turn TPM on';   Desc = 'Restore the Windows default';               Key = '2'; Change = $true }
    @{ Name = 'Compatibility'; Desc = 'See every check for this PC';               Key = '3'; Change = $false }
    @{ Name = 'Exit';          Desc = 'Close this tool';                           Key = '4'; Change = $false }
)
$MainFooter   = ' ' + (Get-KeyHint '↑↓' 'Navigate') + (Get-KeyHint 'Enter' 'Select') + (Get-KeyHint '1-4' 'Shortcut') + (Get-KeyHint 'Esc' 'Quit')
$DialogFooter = ' ' + (Get-KeyHint '←→' 'Choose') + (Get-KeyHint 'Enter' 'Confirm') + (Get-KeyHint 'Esc' 'Cancel')
$BackFooter   = ' ' + (Get-KeyHint 'Esc' 'Back')

function Show-Main([int]$sel) {
    $L = New-Frame
    $s = $script:Sys
    $vw = $HalfW - 2 - 14                                     # room for a value in a half panel

    $device = @(
        ''
        (Get-KV 'Brand'     "$FG$BOLD$(Get-Fit $s.Brand $vw)$NOBOLD")
        (Get-KV 'Model'     "$FG$(Get-Fit $s.Model $vw)")
        (Get-KV 'Type'      "$FG$($s.Type)")
        (Get-KV 'Processor' "$FG$(Get-Fit $s.Cpu $vw)")
        (Get-KV 'Firmware'  "$FG$(Get-Fit $s.Firmware $vw)")
        (Get-KV 'BIOS'      "$FG$(Get-Fit $s.Bios $vw)")
        (Get-KV 'Windows'   "$FG$(Get-Fit $s.Windows $vw)")
        (Get-KV 'Build'     "$FG$($s.BuildText)")
        ''
    )

    $v  = Get-StateView
    $cs = Get-CompatSummary
    $provider = "$FG$($s.TpmProvider)" + $(if ($s.TpmGuess -and $s.TpmProvider -ne 'Unknown') { "$MUTED  (by CPU)" } else { '' })
    $drv  = if ($null -eq $script:DriverStart) { "${MUTED}Unknown" } elseif ($script:DriverStart -eq 4) { "${BAD}Blocked at startup" } else { "${GOOD}Loads at startup" }
    $dev  = if ($null -eq $script:TpmDev) { "${MUTED}Not found" } elseif ($script:DevDisabled) { "${BAD}Disabled" } else { "${GOOD}Enabled" }
    $chip = if ($script:Running) { "${GOOD}Responding" } else { "${BAD}Not responding" }
    $tpm = @(
        ''
        (Get-KV 'Status'   $v.Pill)
        (Get-KV ''         "$MUTED$($v.Note)")
        (Get-KV 'Provider' $provider)
        (Get-KV 'Version'  "${FG}TPM $($s.TpmVer)$MUTED  ·  $($s.TpmForm)")
        (Get-KV 'Driver'   $drv)
        (Get-KV 'Device'   $dev)
        (Get-KV 'Chip'     $chip)
        (Get-KV 'Checks'   "$($cs.Col)●$RST $FG$($cs.Short)")
        ''
    )

    $left  = Get-Panel 'Device' $device $HalfW
    $right = Get-Panel 'TPM' $tpm $HalfW
    for ($i = 0; $i -lt $left.Count; $i++) { $L.Add("  $($left[$i])  $($right[$i])") }
    $L.Add('')

    $inner = $CW - 2
    $rows = @()
    for ($i = 0; $i -lt $Items.Count; $i++) {
        $it = $Items[$i]
        $blocked = $it.Change -and -not $cs.Ok
        $name = $it.Name.PadRight(18)
        $desc = if ($blocked) { 'Not available on this PC - see Compatibility' } else { $it.Desc }
        $key  = "[$($it.Key)] "
        if ($i -eq $sel) {
            $nameCol = if ($blocked) { $FAINT } else { "$FG$BOLD" }
            $row = "$SELBG$ACC ▌ $nameCol$name$NOBOLD$MUTED$desc"
            $rows += $row + (' ' * [Math]::Max($inner - (Get-VLen $row) - $key.Length, 0)) + "$ACC$key"
        } else {
            $nameCol = if ($blocked) { $FAINT } else { $FG }
            $row = "   $nameCol$name$(if ($blocked) { $FAINT } else { $MUTED })$desc"
            $rows += $row + (' ' * [Math]::Max($inner - (Get-VLen $row) - $key.Length, 0)) + "$FAINT$key"
        }
    }
    foreach ($ln in (Get-Panel 'Actions' $rows $CW)) { $L.Add("  $ln") }
    $L.Add('')
    $L.Add("   $($script:MsgCol)●$RST $FG$($script:Msg)$RST")
    Write-Frame $L $MainFooter
}

function Show-Report {
    while ($true) {
        $L = New-Frame
        $rows = @('')
        foreach ($c in $script:Checks) {
            $col = switch ($c.State) { 'pass' { $GOOD } 'warn' { $WARN } 'fail' { $BAD } default { $MUTED } }
            $rows += "  $col●$RST  $FG$($c.Name.PadRight(24))$MUTED$(Get-Fit $c.Detail 62)"
        }
        $rows += ''
        $cs = Get-CompatSummary
        $rows += "  $($cs.Col)$BOLD$($cs.Text)"
        $rows += ''
        foreach ($ln in (Get-Panel "Compatibility  ·  $($script:Sys.DeviceName)" $rows $CW)) { $L.Add("  $ln") }
        $L.Add('')
        $L.Add("   $GOOD●$RST ${MUTED}Passed      $WARN●$RST ${MUTED}Works, but read the note      $BAD●$RST ${MUTED}Blocks the tool      ●$RST ${MUTED}Information$RST")
        Write-Frame $L $BackFooter
        $k = [Console]::ReadKey($true)
        if ($k.Key -in 'Escape', 'Enter', 'Backspace') { return }
    }
}

# A centred dialog. Options are shown left to right; $danger marks the option drawn in red.
function Show-Dialog([string]$title, [string[]]$body, [string[]]$options, [int]$default = 0, [int]$danger = -1, [string]$col = $ACC) {
    $sel = $default
    $inner = $CardW - 2
    while ($true) {
        $L = New-Frame
        $L.Add('')
        $rows = @('')
        foreach ($ln in $body) { $rows += "   $ln" }
        $rows += ''
        $btn = ''
        for ($i = 0; $i -lt $options.Count; $i++) {
            if ($i -eq $sel) { $style = if ($i -eq $danger) { $BTN_BAD } else { $BTN_ACC }; $btn += "$style$BOLD  $($options[$i])  $RST  " }
            else             { $btn += "$KEYBG$FG  $($options[$i])  $RST  " }
        }
        $rows += (' ' * [Math]::Max($inner - (Get-VLen $btn) - 1, 0)) + $btn
        $rows += ''
        Add-Card $L (Get-Panel $title $rows $CardW $col)
        Write-Frame $L $DialogFooter

        $k = [Console]::ReadKey($true)
        switch ($k.Key) {
            'LeftArrow'  { $sel = ($sel + $options.Count - 1) % $options.Count }
            'UpArrow'    { $sel = ($sel + $options.Count - 1) % $options.Count }
            'RightArrow' { $sel = ($sel + 1) % $options.Count }
            'DownArrow'  { $sel = ($sel + 1) % $options.Count }
            'Tab'        { $sel = ($sel + 1) % $options.Count }
            'Enter'      { return $sel }
            'Escape'     { return -1 }
        }
    }
}

function Show-Progress([string]$title, [string]$label, [double]$pct, [string]$col = $ACC) {
    $L = New-Frame
    $L.Add('')
    $p = ([int]$pct).ToString().PadLeft(3)
    $rows = @('', "   $FG$label", '', ('   ' + (Get-Meter $pct 60 $col) + "  $FG$p%"), '')
    Add-Card $L (Get-Panel $title $rows $CardW)
    Write-Frame $L "  ${MUTED}Please wait..."
}

function Show-Apply([string]$title, [string]$label, [string]$col) {
    for ($p = 0; $p -le 100; $p += 5) { Show-Progress $title $label $p $col; Start-Sleep -Milliseconds 15 }
}

function Show-Boot {
    $steps = @(
        @{ Text = 'Detecting device and Windows version'; Run = { Update-SysInfo } }
        @{ Text = 'Looking for the TPM';                  Run = { Update-TpmState; Update-TpmInfo } }
        @{ Text = 'Checking drive encryption';            Run = { Update-Encryption } }
        @{ Text = 'Running compatibility checks';         Run = { Update-Compat } }
    )
    for ($n = 0; $n -le $steps.Count; $n++) {
        $L = New-Frame
        $L.Add('')
        $rows = @('')
        for ($i = 0; $i -lt $steps.Count; $i++) {
            if ($i -lt $n)      { $rows += "   $GOOD●$RST  $MUTED$($steps[$i].Text)" }
            elseif ($i -eq $n)  { $rows += "   $ACC●$RST  $FG$($steps[$i].Text)$MUTED ..." }
            else                { $rows += "   $LINE○$RST  $FAINT$($steps[$i].Text)" }
        }
        $rows += ''
        $rows += '   ' + (Get-Meter (100 * $n / $steps.Count) 68 $ACC)
        $rows += ''
        Add-Card $L (Get-Panel 'Starting up' $rows $CardW)
        Write-Frame $L "  ${MUTED}Loading..."
        if ($n -lt $steps.Count) { & $steps[$n].Run; Start-Sleep -Milliseconds 60 }
    }
    Start-Sleep -Milliseconds 150
}

# ================================================================== actions ===
function Test-CanChange {
    $fail = $script:Checks | Where-Object { $_.State -eq 'fail' } | Select-Object -First 1
    if ($fail) { Set-Msg "Not compatible: $($fail.Name) - $($fail.Detail)." $BAD; return $false }
    return $true
}

function Set-DriverStart([int]$value) {
    try {
        Set-ItemProperty -Path $DriverKey -Name Start -Value $value -Type DWord -ErrorAction Stop
        return ((Get-ItemProperty -Path $DriverKey -Name Start).Start -eq $value)
    } catch {
        Set-Msg "Windows blocked the change: $($_.Exception.Message)" $BAD
        return $false
    }
}

# Returns $true when it is safe to turn the TPM off (drive not encrypted).
function Confirm-NoEncryption {
    Update-Encryption
    $vol = $script:Vol

    if ($null -eq $vol) {
        $c = Show-Dialog 'Drive encryption: unknown' @(
            "${FG}The encryption status of drive $($env:SystemDrive) could not be read."
            ''
            "${MUTED}Check Settings > Privacy & security > Device encryption"
            "${MUTED}(or BitLocker). If it is on, turn it off and let it finish."
        ) @('Cancel', 'Encryption is off') 0 -1 $WARN
        return ($c -eq 1)
    }
    if ($vol.VolumeStatus -eq 'FullyDecrypted') { return $true }

    $body = @(
        "${WARN}Drive $($env:SystemDrive) is encrypted ($($vol.VolumeStatus))."
        "${FG}Turning the TPM off now would lock the PC at startup."
    )
    $keys = $vol.KeyProtector | Where-Object { $_.KeyProtectorType -eq 'RecoveryPassword' }
    if ($keys) {
        $body += ''
        $body += "${MUTED}Recovery key (take a photo, just in case):"
        foreach ($k in $keys) { $body += "$FG$BOLD$($k.RecoveryPassword)" }
    }
    $body += ''
    $body += "${MUTED}Decrypting is safe but can take 30-60+ minutes."
    $c = Show-Dialog 'Drive encryption: on' $body @('Cancel', 'Decrypt and continue') 0 -1 $WARN
    if ($c -ne 1) { return $false }

    if ($vol.VolumeStatus -ne 'DecryptionInProgress') { Disable-BitLocker -MountPoint $env:SystemDrive | Out-Null }
    do {
        $vol = Get-BitLockerVolume -MountPoint $env:SystemDrive
        Show-Progress 'Decrypting drive' 'Keep the PC plugged in and leave this window open.' (100 - $vol.EncryptionPercentage) $WARN
        if ($vol.VolumeStatus -ne 'FullyDecrypted') { Start-Sleep -Seconds 5 }
    } while ($vol.VolumeStatus -ne 'FullyDecrypted')
    Update-Encryption
    return $true
}

function Request-Restart {
    $c = Show-Dialog 'Restart required' @(
        "${FG}The change takes effect after a restart."
        "${MUTED}Save your work before restarting."
    ) @('Later', 'Restart now') 0
    if ($c -ne 1) { return }

    shutdown.exe /r /t 6 | Out-Null
    if ($LASTEXITCODE -ne 0) { Set-Msg 'Could not restart automatically. Restart from the Start menu.' $BAD; return }
    for ($s = 5; $s -ge 1; $s--) {
        Show-Progress 'Restarting' "Restarting in $s seconds..." ((6 - $s) * 20)
        Start-Sleep -Seconds 1
    }
    Exit-Tool
}

function Disable-Tpm2 {
    Update-All
    if (-not (Test-CanChange)) { return }
    if ($script:DriverStart -eq 4) { Set-Msg 'The TPM is already set to off.' $GOOD; return }
    if (-not (Confirm-NoEncryption)) { Set-Msg 'Cancelled. Nothing was changed.' $WARN; return }

    $body = @(
        "$WARN●$RST  ${FG}Windows Hello (PIN, face, fingerprint) will stop working."
        "   ${MUTED}Make sure you know your account password to sign in."
        "$WARN●$RST  ${FG}Games and apps that require a TPM (e.g. Valorant) won't start."
    )
    if ($script:Sys.Domain) { $body += "$WARN●$RST  ${FG}This is a work/school PC - your IT may require the TPM." }
    $body += "$GOOD●$RST  ${FG}You can undo this any time with 'Turn TPM on'."
    $c = Show-Dialog 'Turn TPM off?' $body @('Cancel', 'Turn off') 0 1 $WARN
    if ($c -ne 1) { Set-Msg 'Cancelled. Nothing was changed.' $WARN; return }

    Show-Apply 'Turning TPM off' 'Blocking the TPM driver at startup...' $BAD
    if (-not (Set-DriverStart 4)) { return }
    Update-All
    Set-Msg 'TPM set to off. Restart to finish.' $GOOD
    Request-Restart
}

function Enable-Tpm2 {
    Update-All
    if (-not (Test-CanChange)) { return }
    if ($script:DriverStart -ne 4 -and -not $script:DevDisabled) { Set-Msg 'The TPM is already set to on.' $GOOD; return }

    Show-Apply 'Turning TPM on' 'Allowing the TPM driver at startup...' $GOOD
    if (-not (Set-DriverStart 3)) { return }

    # The device itself can also be marked disabled - switch that back on too.
    if ($script:DevDisabled) {
        $ok = $true
        try { Enable-PnpDevice -InstanceId $script:TpmDev.InstanceId -Confirm:$false -ErrorAction Stop }
        catch {
            pnputil.exe /enable-device "$($script:TpmDev.InstanceId)" | Out-Null
            if ($LASTEXITCODE -ne 0) { $ok = $false }
        }
        if (-not $ok) {
            Update-All
            Set-Msg 'Device still disabled: Device Manager > Security devices > TPM > Enable device.' $BAD
            return
        }
    }
    Update-All
    Set-Msg 'TPM set to on. Restart to finish.' $GOOD
    Request-Restart
}

# ================================================================== console setup ===
function Initialize-Console {
    $Host.UI.RawUI.WindowTitle = $AppName
    try {
        # Output: turn on colour codes.
        $hOut = [TpmCtrl.Native]::GetStdHandle(-11); $m = [uint32]0
        [void][TpmCtrl.Native]::GetConsoleMode($hOut, [ref]$m)
        [void][TpmCtrl.Native]::SetConsoleMode($hOut, [uint32]($m -bor 4))
        # Input: turn off QuickEdit, so clicking in the window can't freeze the tool.
        $hIn = [TpmCtrl.Native]::GetStdHandle(-10); $mi = [uint32]0
        if ([TpmCtrl.Native]::GetConsoleMode($hIn, [ref]$mi)) {
            $script:OrigInMode = $mi
            [void][TpmCtrl.Native]::SetConsoleMode($hIn, [uint32](($mi -band 0xFFBF) -bor 0x80))
        }
    } catch { }
    try {
        $raw = $Host.UI.RawUI
        $max = $raw.MaxPhysicalWindowSize
        $size = New-Object Management.Automation.Host.Size([Math]::Min($WinCols, $max.Width), [Math]::Min($WinRows, $max.Height))
        $raw.WindowSize = New-Object Management.Automation.Host.Size([Math]::Min($raw.WindowSize.Width, $size.Width), [Math]::Min($raw.WindowSize.Height, $size.Height))
        $raw.BufferSize = $size      # buffer = window: no scrollbar
        $raw.WindowSize = $size
    } catch { }
    try { [Console]::CursorVisible = $false } catch { }
    [Console]::Write("$BGC$E[2J$E[H")
}

function Exit-Tool {
    try {
        if ($null -ne $script:OrigInMode) { [void][TpmCtrl.Native]::SetConsoleMode([TpmCtrl.Native]::GetStdHandle(-10), $script:OrigInMode) }
    } catch { }
    try { [Console]::CursorVisible = $true } catch { }
    [Console]::Write("$E[0m")
    Clear-Host
    exit
}

# ================================================================== main ===
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

if ($Preview) {
    if ($Hold) { Initialize-Console }
    Update-SysInfo; Update-All
    if ($Hold -and $Screen -eq 'report') { Show-Report; Exit-Tool }
    if ($Hold -and $Screen -eq 'dialog') {
        [void](Show-Dialog 'Turn TPM off?' @(
            "$WARN●$RST  ${FG}Windows Hello (PIN, face, fingerprint) will stop working."
            "   ${MUTED}Make sure you know your account password to sign in."
            "$WARN●$RST  ${FG}Games and apps that require a TPM (e.g. Valorant) won't start."
            "$GOOD●$RST  ${FG}You can undo this any time with 'Turn TPM on'."
        ) @('Cancel', 'Turn off') 1 1 $WARN)
        Exit-Tool
    }
    Show-Main 0
    if ($Hold) { [void][Console]::ReadKey($true); Exit-Tool }
    [Console]::Write("$E[0m`r`n")
    return
}

Initialize-Console
Show-Boot

$sel = 0
while ($true) {
    Show-Main $sel
    $k = [Console]::ReadKey($true)
    $pick = -1
    switch ($k.Key) {
        'UpArrow'   { $sel = ($sel + $Items.Count - 1) % $Items.Count }
        'DownArrow' { $sel = ($sel + 1) % $Items.Count }
        'Enter'     { $pick = $sel }
        'Escape'    { Exit-Tool }
    }
    if ('1', '2', '3', '4' -contains [string]$k.KeyChar) { $sel = [int][string]$k.KeyChar - 1; $pick = $sel }

    switch ($pick) {
        0 { Disable-Tpm2 }
        1 { Enable-Tpm2 }
        2 { Show-Report }
        3 { Exit-Tool }
    }
    if ($pick -ge 0) { Update-All }
}
