<#
  Fetch-Dependencies.ps1 - downloads the 3 third-party APKs the scripts need into the
  standard\ and permanent\ folders and verifies their SHA-256.
  Run via Fetch-Dependencies.bat (double-click) or:
      powershell -NoProfile -ExecutionPolicy Bypass -File Fetch-Dependencies.ps1
#>
$ErrorActionPreference = 'Continue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
$root = Split-Path -Parent $MyInvocation.MyCommand.Path

$deps = @(
    @{ Name = 'DirtyFrag-v1.19.apk'
       Url  = 'https://github.com/mitschud/DirtyFrag/releases/download/v1.19/DirtyFrag-v1.19.apk'
       Sha  = 'c764fc7e653b0a3fd770a6f42e6363650b4aa1f5e1f09702f25ab18b087972f4'
       Dirs = @('standard', 'permanent') },
    @{ Name = 'KernelSU_v3.3.2-release.apk'
       Url  = 'https://github.com/tiann/KernelSU/releases/download/v3.3.2/KernelSU_v3.3.2_32767-release.apk'
       Sha  = '6ec8cf9be90b88328e9298702b43be42c1d12f8843c34dddf8de6bee38115790'
       Dirs = @('standard', 'permanent') },
    @{ Name = 'Magisk-v31.1.apk'
       Url  = 'https://github.com/topjohnwu/Magisk/releases/download/v31.1/Magisk-v31.1.apk'
       Sha  = '89cefac0a318afa39fb3880c45c87b036c05bc1ebf02a7a715b7f8d7c26ac6e7'
       Dirs = @('permanent') }
)

function Get-Sha256([string]$path) { (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLower() }

$fail = 0
foreach ($d in $deps) {
    $tmp = Join-Path $env:TEMP $d.Name
    $ok = $false
    if ((Test-Path -LiteralPath $tmp) -and ((Get-Sha256 $tmp) -eq $d.Sha)) { $ok = $true }
    if (-not $ok) {
        Write-Host "Downloading $($d.Name) ..."
        try {
            Invoke-WebRequest -Uri $d.Url -OutFile $tmp -UseBasicParsing
        } catch {
            Write-Host "  download failed: $($_.Exception.Message)" -ForegroundColor Red
            $fail++; continue
        }
        if ((Get-Sha256 $tmp) -ne $d.Sha) {
            Write-Host "  SHA-256 mismatch for $($d.Name) - refusing this file" -ForegroundColor Red
            $fail++; continue
        }
    } else {
        Write-Host "Cached $($d.Name) - hash OK"
    }
    foreach ($dir in $d.Dirs) {
        $dest = Join-Path (Join-Path $root $dir) $d.Name
        Copy-Item -LiteralPath $tmp -Destination $dest -Force
        Write-Host "  -> $dir\$($d.Name)" -ForegroundColor Green
    }
}
if ($fail -gt 0) { Write-Host "FAILED: $fail dependency(ies)" -ForegroundColor Red; exit 1 }
Write-Host "All dependencies ready." -ForegroundColor Green
exit 0
