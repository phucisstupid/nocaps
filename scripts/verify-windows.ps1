Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
Push-Location $repoRoot
try {
    foreach ($asset in @('NoCaps.exe', 'NoCaps-Windows-x64.zip')) {
        $path = Join-Path 'build' $asset
        $checksumPath = "$path.sha256"
        if (-not (Test-Path -PathType Leaf $path) -or (Get-Item $path).Length -le 0) {
            throw "Missing or empty Windows artifact: $path"
        }
        if (-not (Test-Path -PathType Leaf $checksumPath) -or (Get-Item $checksumPath).Length -le 0) {
            throw "Missing or empty checksum file: $checksumPath"
        }
        $expected = "$((Get-FileHash -Algorithm SHA256 $path).Hash.ToLowerInvariant())  $asset`n"
        $actual = [System.IO.File]::ReadAllText((Resolve-Path $checksumPath).Path, [System.Text.Encoding]::ASCII)
        if ($actual -cne $expected) {
            throw "Checksum format, line ending, or digest mismatch in $checksumPath"
        }
    }

    $plistText = Get-Content -Raw 'Info.plist'
    if ($plistText -notmatch '<key>CFBundleShortVersionString</key>\s*<string>([0-9]+\.[0-9]+(?:\.[0-9]+)?)</string>') {
        throw 'Could not read CFBundleShortVersionString from Info.plist.'
    }
    $expectedVersion = $Matches[1]
    $exePath = Join-Path 'build' 'NoCaps.exe'
    $zipPath = Join-Path 'build' 'NoCaps-Windows-x64.zip'

    $versionInfo = (Get-Item $exePath).VersionInfo
    if ($versionInfo.ProductVersion -cne $expectedVersion -or $versionInfo.FileVersion -cne $expectedVersion) {
        throw "NoCaps.exe version ($($versionInfo.ProductVersion) / $($versionInfo.FileVersion)) does not match Info.plist ($expectedVersion)."
    }

    $extractDir = Join-Path ([System.IO.Path]::GetTempPath()) ("nocaps-win-verify-" + [System.Guid]::NewGuid().ToString('N'))
    try {
        Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force
        $entries = @(Get-ChildItem -Path $extractDir -Recurse -Force)
        if ($entries.Count -ne 1 -or $entries[0].PSIsContainer -or $entries[0].Name -cne 'NoCaps.exe') {
            throw 'NoCaps-Windows-x64.zip must contain only NoCaps.exe.'
        }
        $zipExeHash = (Get-FileHash -Algorithm SHA256 $entries[0].FullName).Hash.ToLowerInvariant()
        $rawExeHash = (Get-FileHash -Algorithm SHA256 $exePath).Hash.ToLowerInvariant()
        if ($zipExeHash -cne $rawExeHash) {
            throw 'Extracted NoCaps.exe does not match build/NoCaps.exe.'
        }
    } finally {
        Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    if (-not [System.BitConverter]::IsLittleEndian) {
        throw 'PE verification requires a little-endian host.'
    }

    function Read-PeUInt16([byte[]]$Bytes, [int64]$Offset) {
        if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) {
            throw "Truncated PE image while reading UInt16 at offset $Offset."
        }
        return [int][System.BitConverter]::ToUInt16($Bytes, [int]$Offset)
    }

    function Read-PeUInt32([byte[]]$Bytes, [int64]$Offset) {
        if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) {
            throw "Truncated PE image while reading UInt32 at offset $Offset."
        }
        return [int64][System.BitConverter]::ToUInt32($Bytes, [int]$Offset)
    }

    function Read-PeAsciiZ([byte[]]$Bytes, [int64]$Offset, [int64]$Limit) {
        if ($Offset -lt 0 -or $Offset -ge $Limit -or $Limit -gt $Bytes.Length) {
            throw "Invalid PE ASCII string range [$Offset, $Limit)."
        }
        $end = $Offset
        while ($end -lt $Limit -and $Bytes[[int]$end] -ne 0) {
            $b = $Bytes[[int]$end]
            if ($b -lt 0x20 -or $b -gt 0x7E) {
                throw "Non-ASCII byte 0x$($b.ToString('X2')) in PE import DLL name at offset $end."
            }
            $end++
        }
        if ($end -ge $Limit) {
            throw "Unterminated PE import DLL name at offset $Offset."
        }
        $len = [int]($end - $Offset)
        if ($len -eq 0) {
            throw "Empty PE import DLL name at offset $Offset."
        }
        return [System.Text.Encoding]::ASCII.GetString($Bytes, [int]$Offset, $len)
    }

    function Resolve-PeRva([int64]$Rva, [object[]]$Sections, [int64]$SizeOfHeaders, [int64]$FileLength) {
        if ($Rva -le 0) {
            throw "Invalid PE RVA: 0x$($Rva.ToString('X8'))."
        }
        $minSectionVa = [int64]::MaxValue
        foreach ($section in $Sections) {
            $va = [int64]$section.VirtualAddress
            if ($va -gt 0 -and $va -lt $minSectionVa) {
                $minSectionVa = $va
            }
            $virtualSpan = if ($section.VirtualSize -gt 0) {
                [Math]::Max([int64]$section.VirtualSize, [int64]$section.SizeOfRawData)
            } else {
                [int64]$section.SizeOfRawData
            }
            if ($virtualSpan -le 0) {
                continue
            }
            if ($Rva -ge $va -and $Rva -lt ($va + $virtualSpan)) {
                $rel = $Rva - $va
                if ($section.PointerToRawData -le 0 -or $section.SizeOfRawData -le 0 -or $rel -ge $section.SizeOfRawData) {
                    throw "PE RVA 0x$($Rva.ToString('X8')) falls outside file-backed section data."
                }
                $fileOffset = [int64]$section.PointerToRawData + $rel
                $sectionEnd = [Math]::Min([int64]$section.PointerToRawData + [int64]$section.SizeOfRawData, $FileLength)
                if ($fileOffset -ge $sectionEnd) {
                    throw "PE RVA 0x$($Rva.ToString('X8')) resolves past end of file ($FileLength bytes)."
                }
                return @{
                    FileOffset = $fileOffset
                    Limit      = $sectionEnd
                }
            }
        }
        $headerLimit = [Math]::Min($SizeOfHeaders, [Math]::Min($minSectionVa, $FileLength))
        if ($Rva -lt $headerLimit) {
            return @{
                FileOffset = $Rva
                Limit      = $headerLimit
            }
        }
        throw "Could not resolve PE RVA 0x$($Rva.ToString('X8')) to a file offset."
    }

    function Get-PeImageInfo([byte[]]$Bytes) {
        if ($Bytes.Length -lt 0x40) {
            throw "PE image is too small ($($Bytes.Length) bytes)."
        }
        $dosMagic = Read-PeUInt16 $Bytes 0
        if ($dosMagic -ne 0x5A4D) {
            throw "Invalid DOS header magic: 0x$($dosMagic.ToString('X4')) (expected 0x5A4D)."
        }
        $peOffset = Read-PeUInt32 $Bytes 0x3C
        if ($peOffset -lt 0x40 -or ($peOffset + 24) -gt $Bytes.Length) {
            throw "Invalid PE header offset: $peOffset."
        }
        $peSignature = Read-PeUInt32 $Bytes $peOffset
        if ($peSignature -ne 0x00004550) {
            throw "Invalid PE signature: 0x$($peSignature.ToString('X8')) (expected 0x00004550)."
        }
        $coffOffset = $peOffset + 4
        $machine = Read-PeUInt16 $Bytes $coffOffset
        $numberOfSections = Read-PeUInt16 $Bytes ($coffOffset + 2)
        $sizeOfOptionalHeader = Read-PeUInt16 $Bytes ($coffOffset + 16)
        $characteristics = Read-PeUInt16 $Bytes ($coffOffset + 18)
        $optOffset = $coffOffset + 20
        if ($sizeOfOptionalHeader -lt 2 -or ($optOffset + $sizeOfOptionalHeader) -gt $Bytes.Length) {
            throw "Invalid PE optional header size: $sizeOfOptionalHeader."
        }
        $optionalMagic = Read-PeUInt16 $Bytes $optOffset
        $dataDirRelOffset = if ($optionalMagic -eq 0x020B) {
            112
        } elseif ($optionalMagic -eq 0x010B) {
            96
        } else {
            throw "Unsupported PE optional header magic: 0x$($optionalMagic.ToString('X4'))."
        }
        if ($sizeOfOptionalHeader -lt $dataDirRelOffset) {
            throw "PE optional header ($sizeOfOptionalHeader bytes) is shorter than required ($dataDirRelOffset bytes)."
        }
        $sizeOfHeaders = Read-PeUInt32 $Bytes ($optOffset + 60)
        $subsystem = Read-PeUInt16 $Bytes ($optOffset + 68)
        $dllCharacteristics = Read-PeUInt16 $Bytes ($optOffset + 70)
        $numberOfRvaAndSizes = Read-PeUInt32 $Bytes ($optOffset + $dataDirRelOffset - 4)
        $maxDirsInHeader = [int64](($sizeOfOptionalHeader - $dataDirRelOffset) -shr 3)
        $effectiveDataDirs = [Math]::Min($numberOfRvaAndSizes, $maxDirsInHeader)
        $dataDirOffset = $optOffset + $dataDirRelOffset
        $sectionTableOffset = $optOffset + $sizeOfOptionalHeader
        if ($numberOfSections -le 0 -or ($sectionTableOffset + ($numberOfSections * 40)) -gt $Bytes.Length) {
            throw "Invalid PE section table (count=$numberOfSections, offset=$sectionTableOffset)."
        }
        $sections = @(for ($i = 0; $i -lt $numberOfSections; $i++) {
            $secOffset = $sectionTableOffset + ($i * 40)
            @{
                VirtualSize      = Read-PeUInt32 $Bytes ($secOffset + 8)
                VirtualAddress   = Read-PeUInt32 $Bytes ($secOffset + 12)
                SizeOfRawData    = Read-PeUInt32 $Bytes ($secOffset + 16)
                PointerToRawData = Read-PeUInt32 $Bytes ($secOffset + 20)
            }
        })

        $importRva = [int64]0
        $importSize = [int64]0
        if ($effectiveDataDirs -gt 1) {
            $importRva = Read-PeUInt32 $Bytes ($dataDirOffset + 8)
            $importSize = Read-PeUInt32 $Bytes ($dataDirOffset + 12)
        }

        $loadConfigRva = [int64]0
        $loadConfigSize = [int64]0
        if ($effectiveDataDirs -gt 10) {
            $loadConfigRva = Read-PeUInt32 $Bytes ($dataDirOffset + 80)
            $loadConfigSize = Read-PeUInt32 $Bytes ($dataDirOffset + 84)
        }

        $delayImportRva = [int64]0
        $delayImportSize = [int64]0
        if ($effectiveDataDirs -gt 13) {
            $delayImportRva = Read-PeUInt32 $Bytes ($dataDirOffset + 104)
            $delayImportSize = Read-PeUInt32 $Bytes ($dataDirOffset + 108)
        }

        $loadConfigStructSize = [int64]0
        $dependentLoadFlags = $null
        if ($loadConfigRva -ne 0 -or $loadConfigSize -ne 0) {
            if ($loadConfigRva -eq 0 -or $loadConfigSize -lt 0x40) {
                throw "Malformed PE Load Config Directory entry (RVA=0x$($loadConfigRva.ToString('X8')), Size=$loadConfigSize)."
            }
            $loadConfigLoc = Resolve-PeRva $loadConfigRva $sections $sizeOfHeaders $Bytes.Length
            $loadConfigStructSize = Read-PeUInt32 $Bytes $loadConfigLoc.FileOffset
            if ($loadConfigStructSize -lt 0x40 -or ($loadConfigLoc.FileOffset + $loadConfigStructSize) -gt $loadConfigLoc.Limit) {
                throw "Malformed or truncated PE Load Config structure (Size=$loadConfigStructSize)."
            }
            $depFlagsOffset = if ($optionalMagic -eq 0x020B) { 0x4E } else { 0x36 }
            if ($loadConfigStructSize -ge ($depFlagsOffset + 2)) {
                $dependentLoadFlags = Read-PeUInt16 $Bytes ($loadConfigLoc.FileOffset + $depFlagsOffset)
            }
        }

        $importedDllSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        if ($importRva -ne 0 -or $importSize -ne 0) {
            if ($importRva -eq 0 -or $importSize -lt 20) {
                throw "Malformed PE Import Directory entry (RVA=0x$($importRva.ToString('X8')), Size=$importSize)."
            }
            $importLoc = Resolve-PeRva $importRva $sections $sizeOfHeaders $Bytes.Length
            $descOffset = [int64]$importLoc.FileOffset
            $sawTerminator = $false
            while (($descOffset + 20) -le $importLoc.Limit) {
                $origFirstThunk = Read-PeUInt32 $Bytes $descOffset
                $timeDateStamp = Read-PeUInt32 $Bytes ($descOffset + 4)
                $forwarderChain = Read-PeUInt32 $Bytes ($descOffset + 8)
                $nameRva = Read-PeUInt32 $Bytes ($descOffset + 12)
                $firstThunk = Read-PeUInt32 $Bytes ($descOffset + 16)
                if ($origFirstThunk -eq 0 -and $timeDateStamp -eq 0 -and $forwarderChain -eq 0 -and $nameRva -eq 0 -and $firstThunk -eq 0) {
                    $sawTerminator = $true
                    break
                }
                if ($nameRva -eq 0) {
                    throw "Malformed PE Import Descriptor at offset $descOffset (Name RVA is 0)."
                }
                $nameLoc = Resolve-PeRva $nameRva $sections $sizeOfHeaders $Bytes.Length
                $dllName = (Read-PeAsciiZ $Bytes $nameLoc.FileOffset $nameLoc.Limit).ToLowerInvariant()
                [void]$importedDllSet.Add($dllName)
                $descOffset += 20
            }
            if (-not $sawTerminator) {
                throw 'PE Import Directory is missing its terminating null descriptor.'
            }
        }

        return @{
            Machine              = $machine
            Characteristics      = $characteristics
            OptionalMagic        = $optionalMagic
            Subsystem            = $subsystem
            DllCharacteristics   = $dllCharacteristics
            LoadConfigRva        = $loadConfigRva
            LoadConfigSize       = $loadConfigSize
            LoadConfigStructSize = $loadConfigStructSize
            DependentLoadFlags   = $dependentLoadFlags
            DelayImportRva       = $delayImportRva
            DelayImportSize      = $delayImportSize
            ImportedDlls         = @($importedDllSet | Sort-Object)
        }
    }

    $peBytes = [System.IO.File]::ReadAllBytes((Resolve-Path $exePath).Path)
    $peInfo = Get-PeImageInfo $peBytes
    if ($peInfo.Machine -ne 0x8664) {
        throw "build/NoCaps.exe must target x64 (Machine=0x$($peInfo.Machine.ToString('X4')), expected 0x8664)."
    }
    if (($peInfo.Characteristics -band 0x0002) -eq 0 -or ($peInfo.Characteristics -band 0x2000) -ne 0) {
        throw "build/NoCaps.exe must be a non-DLL executable image (Characteristics=0x$($peInfo.Characteristics.ToString('X4')))."
    }
    if ($peInfo.OptionalMagic -ne 0x020B) {
        throw "build/NoCaps.exe must be a PE32+ image (Magic=0x$($peInfo.OptionalMagic.ToString('X4')), expected 0x020B)."
    }
    if ($peInfo.Subsystem -ne 2) {
        throw "build/NoCaps.exe must use IMAGE_SUBSYSTEM_WINDOWS_GUI (Subsystem=$($peInfo.Subsystem), expected 2)."
    }
    $requiredDllFlags = @(
        @{ Name = 'HIGH_ENTROPY_VA'; Mask = 0x0020 }
        @{ Name = 'DYNAMIC_BASE';    Mask = 0x0040 }
        @{ Name = 'NX_COMPAT';       Mask = 0x0100 }
    )
    $missingDllFlags = @(
        foreach ($flag in $requiredDllFlags) {
            if (($peInfo.DllCharacteristics -band $flag.Mask) -eq 0) {
                $flag.Name
            }
        }
    )
    if ($missingDllFlags.Count -gt 0) {
        throw "build/NoCaps.exe is missing required PE DllCharacteristics flag(s): $($missingDllFlags -join ', ') (actual: 0x$($peInfo.DllCharacteristics.ToString('X4')))."
    }
    if ($peInfo.DelayImportRva -ne 0 -or $peInfo.DelayImportSize -ne 0) {
        throw "build/NoCaps.exe must not have a Delay Import Directory (RVA=0x$($peInfo.DelayImportRva.ToString('X8')), Size=$($peInfo.DelayImportSize))."
    }
    if ($peInfo.LoadConfigRva -eq 0) {
        throw 'build/NoCaps.exe must include a PE Load Config Directory with DependentLoadFlags = LOAD_LIBRARY_SEARCH_SYSTEM32 (0x0800) (LoadConfigRva=0x00000000).'
    }
    if ($null -eq $peInfo.DependentLoadFlags -or ($peInfo.DependentLoadFlags -band 0x0800) -eq 0) {
        $actualFlags = if ($null -eq $peInfo.DependentLoadFlags) { 'absent' } else { "0x$($peInfo.DependentLoadFlags.ToString('X4'))" }
        throw "build/NoCaps.exe Load Config DependentLoadFlags must include LOAD_LIBRARY_SEARCH_SYSTEM32 (0x0800) (actual: $actualFlags, LoadConfig.Size=$($peInfo.LoadConfigStructSize))."
    }
    $importedDlls = @($peInfo.ImportedDlls)
    if ($importedDlls.Count -eq 0) {
        throw 'build/NoCaps.exe has an empty PE Import Directory Table.'
    }
    $crtDllPattern = '^(?:api-ms-win-crt-|u?crtbase|vcruntime|msvcp|msvcr|concrt|vccorlib)'
    $crtDlls = @($importedDlls | Where-Object { $_ -cmatch $crtDllPattern })
    if ($crtDlls.Count -gt 0) {
        throw "build/NoCaps.exe must not import CRT/UCRT DLLs (found: $($crtDlls -join ', '))."
    }
    $allowedDlls = @(
        'kernel32.dll'
        'user32.dll'
        'shell32.dll'
        'advapi32.dll'
    )
    $unexpectedDlls = @($importedDlls | Where-Object { $_ -cnotin $allowedDlls })
    if ($unexpectedDlls.Count -gt 0) {
        throw "build/NoCaps.exe imported unexpected DLL(s): $($unexpectedDlls -join ', ') (allowed KnownDLLs: $($allowedDlls -join ', '))."
    }

    Write-Output "Verified build/NoCaps.exe PE32+ (x64, GUI, DllCharacteristics=0x$($peInfo.DllCharacteristics.ToString('X4')), DependentLoadFlags=0x$($peInfo.DependentLoadFlags.ToString('X4')), imports: $($importedDlls -join ', '))"
} finally {
    Pop-Location
}
