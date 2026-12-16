Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
Push-Location $repoRoot
try {
    cmake -S Windows -B .build/windows -A x64
    if ($LASTEXITCODE -ne 0) { throw 'CMake configuration failed.' }
    cmake --build .build/windows --config Release --parallel
    if ($LASTEXITCODE -ne 0) { throw 'Windows build failed.' }
    ctest --test-dir .build/windows -C Release --output-on-failure
    if ($LASTEXITCODE -ne 0) { throw 'Windows self-checks failed.' }

    New-Item -ItemType Directory -Force build | Out-Null
    $executable = Join-Path 'build' 'NoCaps.exe'
    Copy-Item .build/windows/Release/NoCaps.exe -Destination $executable -Force
    $archive = Join-Path 'build' 'NoCaps-Windows-x64.zip'
    Compress-Archive -Path $executable -DestinationPath $archive -CompressionLevel Optimal -Force
    foreach ($file in @($archive, $executable)) {
        $checksum = (Get-FileHash -Algorithm SHA256 $file).Hash.ToLowerInvariant()
        $checksumPath = Join-Path $repoRoot "$file.sha256"
        [System.IO.File]::WriteAllText(
            $checksumPath,
            "$checksum  $(Split-Path $file -Leaf)`n",
            [System.Text.Encoding]::ASCII
        )
    }
    & (Join-Path $PSScriptRoot 'verify-windows.ps1')
    Write-Output "Built $(Join-Path $repoRoot $archive)"
} finally {
    Pop-Location
}
