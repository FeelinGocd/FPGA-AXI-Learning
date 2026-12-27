param(
    [Parameter(Mandatory = $true)]
    [string]$Test,
    [switch]$Gui
)

$ErrorActionPreference = 'Stop'

$MS   = 'E:\FPGA\ModelSim\modeltech64_10.5\win64'
$Root = Split-Path -Parent $PSScriptRoot
$Flist = Join-Path $PSScriptRoot "filelists\$Test.f"
$Work  = Join-Path $PSScriptRoot 'work'

if (-not (Test-Path $Flist)) {
    Write-Error "Filelist not found: $Flist"
}

$env:PATH = "$MS;$env:PATH"
Push-Location $PSScriptRoot
try {
    if (Test-Path $Work) {
        Remove-Item -Recurse -Force $Work
    }
    & "$MS\vlib.exe" work | Out-Null

    # Read filelist (ignore blank lines and # comments), resolve paths relative to repo root
    $Files = Get-Content $Flist | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') } | ForEach-Object {
        Join-Path $Root $_
    }

    Write-Host "=== [VLOG -sv] Compiling $Test ($($Files.Count) files) ==="
    & "$MS\vlog.exe" -sv -work work -lint -error 2623 @Files
    if ($LASTEXITCODE -ne 0) {
        Write-Error "vlog failed with exit code $LASTEXITCODE"
    }

    if ($Gui) {
        Write-Host "=== [VSIM GUI] Launching $Test ==="
        & "$MS\vsim.exe" -voptargs=+acc "work.$Test"
    } else {
        Write-Host "=== [VSIM -c] Running $Test ==="
        & "$MS\vsim.exe" -c -voptargs=+acc "work.$Test" -do "run -all; quit -f"
        if ($LASTEXITCODE -ne 0) {
            Write-Error "vsim failed with exit code $LASTEXITCODE"
        }
    }
} finally {
    Pop-Location
}
