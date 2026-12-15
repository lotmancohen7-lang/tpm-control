<#
    Builds the release zip: dist\TPM-Control-v<version>.zip
    Checks the script first (UTF-8 BOM and syntax), and when run by the release
    workflow, checks that the git tag matches $AppVersion.
#>
param([string]$OutDir = (Join-Path $PSScriptRoot 'dist'))

$ErrorActionPreference = 'Stop'
$src = Join-Path $PSScriptRoot 'src\TpmControl.ps1'

# --- checks ---
$bytes = [IO.File]::ReadAllBytes($src)
if (-not ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)) {
    throw 'src\TpmControl.ps1 must be saved as UTF-8 with BOM (Windows PowerShell 5.1 needs it).'
}
$errs = $null
[void][Management.Automation.Language.Parser]::ParseFile($src, [ref]$null, [ref]$errs)
if ($errs) { throw "Syntax errors in src\TpmControl.ps1:`n" + (($errs | ForEach-Object { "  line $($_.Extent.StartLineNumber): $($_.Message)" }) -join "`n") }

$m = [regex]::Match((Get-Content $src -Raw), '\$AppVersion\s*=\s*''([^'']+)''')
if (-not $m.Success) { throw 'Could not find $AppVersion in src\TpmControl.ps1.' }
$version = $m.Groups[1].Value
if ($env:GITHUB_REF_TYPE -eq 'tag' -and $env:GITHUB_REF_NAME -ne "v$version") {
    throw "Tag $env:GITHUB_REF_NAME does not match `$AppVersion $version (expected v$version)."
}

# --- package ---
$name  = "TPM-Control-v$version"
$stage = Join-Path $OutDir 'TPM Control'
$zip   = Join-Path $OutDir "$name.zip"
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
if (Test-Path $zip)   { Remove-Item $zip -Force }
New-Item -ItemType Directory -Force (Join-Path $stage 'src') | Out-Null

Copy-Item (Join-Path $PSScriptRoot 'TPM Control.bat') $stage
Copy-Item $src (Join-Path $stage 'src')
foreach ($f in 'README.md', 'LICENSE', 'CHANGELOG.md') { Copy-Item (Join-Path $PSScriptRoot $f) $stage }

Compress-Archive -Path $stage -DestinationPath $zip
Remove-Item $stage -Recurse -Force
Write-Output "Built $zip"
