param(
    [switch]$SelfTest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
Push-Location $repoRoot
try {
    if (-not [System.BitConverter]::IsLittleEndian) {
        throw 'PE verification requires a little-endian host.'
    }

    $peHighBit = [int64]1 -shl 31
    $peLow31Mask = $peHighBit - 1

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

    function Read-PeResourceDirectoryEntries([byte[]]$Bytes, [int64]$ResRootOffset, [int64]$ResLimit, [int64]$DirRelOffset) {
        $dirOffset = $ResRootOffset + $DirRelOffset
        if ($DirRelOffset -lt 0 -or ($dirOffset + 16) -gt $ResLimit) {
            throw "Truncated PE Resource Directory header at relative offset 0x$($DirRelOffset.ToString('X'))."
        }
        $numNamed = Read-PeUInt16 $Bytes ($dirOffset + 12)
        $numId = Read-PeUInt16 $Bytes ($dirOffset + 14)
        $total = $numNamed + $numId
        $tableEnd = $dirOffset + 16 + ([int64]$total * 8)
        if ($tableEnd -gt $ResLimit) {
            throw "Truncated PE Resource Directory entry table at relative offset 0x$($DirRelOffset.ToString('X')) (entries=$total)."
        }
        $entries = @(
            for ($i = 0; $i -lt $total; $i++) {
                $entryOffset = $dirOffset + 16 + ([int64]$i * 8)
                $nameOrId = Read-PeUInt32 $Bytes $entryOffset
                $offsetToData = Read-PeUInt32 $Bytes ($entryOffset + 4)
                @{
                    IsNamed   = (($nameOrId -band $peHighBit) -ne 0)
                    Id        = [int64]($nameOrId -band $peLow31Mask)
                    IsSubdir  = (($offsetToData -band $peHighBit) -ne 0)
                    RelOffset = [int64]($offsetToData -band $peLow31Mask)
                }
            }
        )
        return , $entries
    }

    function Read-PeResourceDataPayload([byte[]]$Bytes, [int64]$ResRootOffset, [int64]$ResLimit, [int64]$DataEntryRelOffset, [object[]]$Sections, [int64]$SizeOfHeaders) {
        $entryOffset = $ResRootOffset + $DataEntryRelOffset
        if ($DataEntryRelOffset -lt 0 -or ($entryOffset + 16) -gt $ResLimit) {
            throw "Truncated PE Resource Data Entry at relative offset 0x$($DataEntryRelOffset.ToString('X'))."
        }
        $dataRva = Read-PeUInt32 $Bytes $entryOffset
        $dataSize = Read-PeUInt32 $Bytes ($entryOffset + 4)
        if ($dataSize -le 0) {
            throw "Malformed PE Resource Data Entry at relative offset 0x$($DataEntryRelOffset.ToString('X')) (Size=$dataSize)."
        }
        $dataLoc = Resolve-PeRva $dataRva $Sections $SizeOfHeaders $Bytes.Length
        if (($dataLoc.FileOffset + $dataSize) -gt $dataLoc.Limit) {
            throw "Truncated PE Resource payload (RVA=0x$($dataRva.ToString('X8')), Size=$dataSize)."
        }
        $payload = New-Object byte[] ([int]$dataSize)
        [System.Buffer]::BlockCopy($Bytes, [int]$dataLoc.FileOffset, $payload, 0, [int]$dataSize)
        return @{
            Bytes = $payload
        }
    }

    function Get-PeResources([byte[]]$Bytes, [int64]$ResourceRva, [int64]$ResourceSize, [object[]]$Sections, [int64]$SizeOfHeaders) {
        $manifests = @{}
        $groupIcons = @{}
        $iconIds = [System.Collections.Generic.HashSet[int]]::new()
        if ($ResourceRva -eq 0 -and $ResourceSize -eq 0) {
            return @{
                Manifests  = $manifests
                GroupIcons = $groupIcons
                IconIds    = $iconIds
            }
        }
        if ($ResourceRva -eq 0 -or $ResourceSize -lt 16) {
            throw "Malformed PE Resource Directory entry (RVA=0x$($ResourceRva.ToString('X8')), Size=$ResourceSize)."
        }
        $resLoc = Resolve-PeRva $ResourceRva $Sections $SizeOfHeaders $Bytes.Length
        $resRootOffset = [int64]$resLoc.FileOffset
        $resLimit = [Math]::Min([int64]$resLoc.Limit, $resRootOffset + $ResourceSize)

        $typeEntries = @(Read-PeResourceDirectoryEntries $Bytes $resRootOffset $resLimit 0)
        foreach ($typeEntry in $typeEntries) {
            if ($typeEntry.IsNamed) {
                continue
            }
            $typeId = $typeEntry.Id
            if ($typeId -ne 3 -and $typeId -ne 14 -and $typeId -ne 24) {
                continue
            }
            if (-not $typeEntry.IsSubdir) {
                throw "Malformed PE Resource Type $typeId entry (expected subdirectory)."
            }
            $nameEntries = @(Read-PeResourceDirectoryEntries $Bytes $resRootOffset $resLimit $typeEntry.RelOffset)
            foreach ($nameEntry in $nameEntries) {
                if ($nameEntry.IsNamed) {
                    continue
                }
                if (-not $nameEntry.IsSubdir) {
                    throw "Malformed PE Resource ID $($nameEntry.Id) under Type $typeId (expected language subdirectory)."
                }
                $resId = [int]$nameEntry.Id
                $langEntries = @(Read-PeResourceDirectoryEntries $Bytes $resRootOffset $resLimit $nameEntry.RelOffset)
                foreach ($langEntry in $langEntries) {
                    if ($langEntry.IsSubdir) {
                        throw "Malformed PE Resource language entry under Type $typeId ID $resId (expected data entry)."
                    }
                    $resData = Read-PeResourceDataPayload $Bytes $resRootOffset $resLimit $langEntry.RelOffset $Sections $SizeOfHeaders
                    $payload = [byte[]]$resData.Bytes
                    if ($typeId -eq 24) {
                        if (-not $manifests.ContainsKey($resId)) {
                            $manifests[$resId] = $payload
                        }
                    } elseif ($typeId -eq 14) {
                        if ($payload.Length -lt 6) {
                            throw "Truncated RT_GROUP_ICON ID $resId header ($($payload.Length) bytes)."
                        }
                        $idReserved = Read-PeUInt16 $payload 0
                        $idType = Read-PeUInt16 $payload 2
                        $idCount = Read-PeUInt16 $payload 4
                        if ($idReserved -ne 0 -or $idType -ne 1 -or $idCount -le 0) {
                            throw "Invalid RT_GROUP_ICON ID $resId header (reserved=$idReserved, type=$idType, count=$idCount)."
                        }
                        $expectedLen = 6 + ($idCount * 14)
                        if ($payload.Length -lt $expectedLen) {
                            throw "Truncated RT_GROUP_ICON ID $resId directory ($($payload.Length) < $expectedLen bytes)."
                        }
                        $frameIconIds = @(
                            for ($f = 0; $f -lt $idCount; $f++) {
                                $entryBase = 6 + ($f * 14)
                                $bytesInRes = Read-PeUInt32 $payload ($entryBase + 8)
                                if ($bytesInRes -le 0) {
                                    throw "Empty icon frame $f in RT_GROUP_ICON ID $resId."
                                }
                                Read-PeUInt16 $payload ($entryBase + 12)
                            }
                        )
                        if (-not $groupIcons.ContainsKey($resId)) {
                            $groupIcons[$resId] = @{
                                FrameCount = $idCount
                                IconIds    = $frameIconIds
                            }
                        }
                    } elseif ($typeId -eq 3) {
                        [void]$iconIds.Add($resId)
                    }
                }
            }
        }

        return @{
            Manifests  = $manifests
            GroupIcons = $groupIcons
            IconIds    = $iconIds
        }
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

        $resourceRva = [int64]0
        $resourceSize = [int64]0
        if ($effectiveDataDirs -gt 2) {
            $resourceRva = Read-PeUInt32 $Bytes ($dataDirOffset + 16)
            $resourceSize = Read-PeUInt32 $Bytes ($dataDirOffset + 20)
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

        $resources = Get-PeResources $Bytes $resourceRva $resourceSize $sections $sizeOfHeaders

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
            Resources            = $resources
        }
    }

    function Assert-NoCapsPeImage([byte[]]$Bytes, [string]$Label = 'build/NoCaps.exe') {
        $peInfo = Get-PeImageInfo $Bytes
        if ($peInfo.Machine -ne 0x8664) {
            throw "$Label must target x64 (Machine=0x$($peInfo.Machine.ToString('X4')), expected 0x8664)."
        }
        if (($peInfo.Characteristics -band 0x0002) -eq 0 -or ($peInfo.Characteristics -band 0x2000) -ne 0) {
            throw "$Label must be a non-DLL executable image (Characteristics=0x$($peInfo.Characteristics.ToString('X4')))."
        }
        if ($peInfo.OptionalMagic -ne 0x020B) {
            throw "$Label must be a PE32+ image (Magic=0x$($peInfo.OptionalMagic.ToString('X4')), expected 0x020B)."
        }
        if ($peInfo.Subsystem -ne 2) {
            throw "$Label must use IMAGE_SUBSYSTEM_WINDOWS_GUI (Subsystem=$($peInfo.Subsystem), expected 2)."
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
            throw "$Label is missing required PE DllCharacteristics flag(s): $($missingDllFlags -join ', ') (actual: 0x$($peInfo.DllCharacteristics.ToString('X4')))."
        }
        if ($peInfo.DelayImportRva -ne 0 -or $peInfo.DelayImportSize -ne 0) {
            throw "$Label must not have a Delay Import Directory (RVA=0x$($peInfo.DelayImportRva.ToString('X8')), Size=$($peInfo.DelayImportSize))."
        }
        if ($peInfo.LoadConfigRva -eq 0) {
            throw "$Label must include a PE Load Config Directory with DependentLoadFlags = LOAD_LIBRARY_SEARCH_SYSTEM32 (0x0800) (LoadConfigRva=0x00000000)."
        }
        if ($null -eq $peInfo.DependentLoadFlags -or ($peInfo.DependentLoadFlags -band 0x0800) -eq 0) {
            $actualFlags = if ($null -eq $peInfo.DependentLoadFlags) { 'absent' } else { "0x$($peInfo.DependentLoadFlags.ToString('X4'))" }
            throw "$Label Load Config DependentLoadFlags must include LOAD_LIBRARY_SEARCH_SYSTEM32 (0x0800) (actual: $actualFlags, LoadConfig.Size=$($peInfo.LoadConfigStructSize))."
        }
        $importedDlls = @($peInfo.ImportedDlls)
        if ($importedDlls.Count -eq 0) {
            throw "$Label has an empty PE Import Directory Table."
        }
        $crtDllPattern = '^(?:api-ms-win-crt-|u?crtbase|vcruntime|msvcp|msvcr|concrt|vccorlib)'
        $crtDlls = @($importedDlls | Where-Object { $_ -cmatch $crtDllPattern })
        if ($crtDlls.Count -gt 0) {
            throw "$Label must not import CRT/UCRT DLLs (found: $($crtDlls -join ', '))."
        }
        $allowedDlls = @(
            'kernel32.dll'
            'user32.dll'
            'shell32.dll'
            'advapi32.dll'
        )
        $unexpectedDlls = @($importedDlls | Where-Object { $_ -cnotin $allowedDlls })
        if ($unexpectedDlls.Count -gt 0) {
            throw "$Label imported unexpected DLL(s): $($unexpectedDlls -join ', ') (allowed KnownDLLs: $($allowedDlls -join ', '))."
        }

        $resources = $peInfo.Resources
        if (-not $resources.Manifests.ContainsKey(1)) {
            throw "$Label is missing embedded RT_MANIFEST resource ID 1."
        }
        $manifestBytes = [byte[]]$resources.Manifests[1]
        $manifestText = [System.Text.Encoding]::UTF8.GetString($manifestBytes).TrimStart([char]0xFEFF)
        $xmlSettings = [System.Xml.XmlReaderSettings]::new()
        $xmlSettings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
        $xmlSettings.XmlResolver = $null
        $manifestDoc = [System.Xml.XmlDocument]::new()
        $manifestDoc.XmlResolver = $null
        $stringReader = [System.IO.StringReader]::new($manifestText)
        try {
            $xmlReader = [System.Xml.XmlReader]::Create($stringReader, $xmlSettings)
            try {
                $manifestDoc.Load($xmlReader)
            } finally {
                $xmlReader.Dispose()
            }
        } finally {
            $stringReader.Dispose()
        }
        $ns = [System.Xml.XmlNamespaceManager]::new($manifestDoc.NameTable)
        $ns.AddNamespace('asm1', 'urn:schemas-microsoft-com:asm.v1')
        $ns.AddNamespace('asm3', 'urn:schemas-microsoft-com:asm.v3')
        $ns.AddNamespace('ws2016', 'http://schemas.microsoft.com/SMI/2016/WindowsSettings')

        $execLevels = @($manifestDoc.SelectNodes('/asm1:assembly/asm3:trustInfo/asm3:security/asm3:requestedPrivileges/asm3:requestedExecutionLevel', $ns))
        if ($execLevels.Count -ne 1 -or $execLevels[0].GetAttribute('level') -cne 'asInvoker' -or $execLevels[0].GetAttribute('uiAccess') -cne 'false') {
            throw "$Label embedded RT_MANIFEST ID 1 must declare requestedExecutionLevel level=`"asInvoker`" uiAccess=`"false`"."
        }
        $dpiNodes = @($manifestDoc.SelectNodes('/asm1:assembly/asm3:application/asm3:windowsSettings/ws2016:dpiAwareness', $ns))
        if ($dpiNodes.Count -ne 1 -or $dpiNodes[0].InnerText.Trim() -cne 'PerMonitorV2') {
            throw "$Label embedded RT_MANIFEST ID 1 must declare PerMonitorV2 dpiAwareness."
        }
        $longPathNodes = @($manifestDoc.SelectNodes('/asm1:assembly/asm3:application/asm3:windowsSettings/ws2016:longPathAware', $ns))
        if ($longPathNodes.Count -ne 1 -or $longPathNodes[0].InnerText.Trim() -cne 'true') {
            throw "$Label embedded RT_MANIFEST ID 1 must declare longPathAware=true."
        }
        $ccNodes = @($manifestDoc.SelectNodes("/asm1:assembly/asm1:dependency/asm1:dependentAssembly/asm1:assemblyIdentity[@name='Microsoft.Windows.Common-Controls' and @version='6.0.0.0']", $ns))
        if ($ccNodes.Count -ne 1) {
            throw "$Label embedded RT_MANIFEST ID 1 must declare Microsoft.Windows.Common-Controls version 6.0.0.0."
        }

        $expectedGroupIcons = @(
            @{ Id = 1; Name = 'active'; ExpectedFrames = 10 }
            @{ Id = 2; Name = 'paused'; ExpectedFrames = 7 }
        )
        foreach ($spec in $expectedGroupIcons) {
            if (-not $resources.GroupIcons.ContainsKey($spec.Id)) {
                throw "$Label is missing embedded RT_GROUP_ICON resource ID $($spec.Id) ($($spec.Name))."
            }
            $group = $resources.GroupIcons[$spec.Id]
            if ($group.FrameCount -ne $spec.ExpectedFrames) {
                throw "$Label embedded RT_GROUP_ICON ID $($spec.Id) ($($spec.Name)) has $($group.FrameCount) frame(s) (expected $($spec.ExpectedFrames))."
            }
            foreach ($iconId in @($group.IconIds)) {
                if (-not $resources.IconIds.Contains($iconId)) {
                    throw "$Label embedded RT_GROUP_ICON ID $($spec.Id) references missing RT_ICON ID $iconId."
                }
            }
        }

        return $peInfo
    }

    function Write-PeUInt16([byte[]]$Buffer, [int]$Offset, [int]$Value) {
        $bytes = [System.BitConverter]::GetBytes([uint16]$Value)
        [System.Array]::Copy($bytes, 0, $Buffer, $Offset, 2)
    }

    function Write-PeUInt32([byte[]]$Buffer, [int]$Offset, [int64]$Value) {
        $bytes = [System.BitConverter]::GetBytes([uint32]$Value)
        [System.Array]::Copy($bytes, 0, $Buffer, $Offset, 4)
    }

    function New-SyntheticGroupIconPayload([int[]]$IconIds) {
        $buf = New-Object byte[] (6 + ($IconIds.Count * 14))
        Write-PeUInt16 $buf 0 0
        Write-PeUInt16 $buf 2 1
        Write-PeUInt16 $buf 4 $IconIds.Count
        for ($i = 0; $i -lt $IconIds.Count; $i++) {
            $base = 6 + ($i * 14)
            $buf[$base] = 16
            $buf[$base + 1] = 16
            Write-PeUInt16 $buf ($base + 4) 1
            Write-PeUInt16 $buf ($base + 6) 32
            Write-PeUInt32 $buf ($base + 8) 4
            Write-PeUInt16 $buf ($base + 12) $IconIds[$i]
        }
        return , $buf
    }

    function New-SyntheticPeImage {
        param(
            [string[]]$Dlls = @('kernel32.dll', 'user32.dll', 'shell32.dll', 'advapi32.dll'),
            [int]$DllCharacteristics = 0x0160,
            [bool]$IncludeLoadConfig = $true,
            [int]$DependentLoadFlags = 0x0800,
            [int64]$DelayImportRva = 0,
            [int64]$DelayImportSize = 0,
            [bool]$IncludeManifest = $true,
            [string]$ManifestXml = '',
            [bool]$IncludeActiveIcon = $true,
            [int]$ActiveIconFrames = 10,
            [bool]$IncludePausedIcon = $true,
            [int]$PausedIconFrames = 7
        )

        if ([string]::IsNullOrEmpty($ManifestXml)) {
            $ManifestXml = [System.IO.File]::ReadAllText((Resolve-Path 'Windows/NoCaps.manifest').Path, [System.Text.Encoding]::UTF8)
        }

        $rdataVa = [int64]0x1000
        $rdataRawOff = 0x200
        $rdataRawSize = 0x400
        $rdata = New-Object byte[] $rdataRawSize

        # Import Directory Table at .rdata + 0x00, DLL name strings starting at .rdata + 0x100.
        $namePos = 0x100
        for ($i = 0; $i -lt $Dlls.Count; $i++) {
            $descPos = $i * 20
            Write-PeUInt32 $rdata ($descPos + 12) ($rdataVa + $namePos)
            $ascii = [System.Text.Encoding]::ASCII.GetBytes($Dlls[$i])
            [System.Array]::Copy($ascii, 0, $rdata, $namePos, $ascii.Length)
            $rdata[$namePos + $ascii.Length] = 0
            $namePos += $ascii.Length + 1
        }
        $importRva = $rdataVa
        $importSize = ($Dlls.Count + 1) * 20

        # Load Config structure (0x140 bytes) at .rdata + 0x200.
        $loadConfigRel = 0x200
        $loadConfigStructSize = 0x140
        $loadConfigRva = [int64]0
        $loadConfigSize = [int64]0
        if ($IncludeLoadConfig) {
            Write-PeUInt32 $rdata $loadConfigRel $loadConfigStructSize
            Write-PeUInt16 $rdata ($loadConfigRel + 0x4E) $DependentLoadFlags
            $loadConfigRva = $rdataVa + $loadConfigRel
            $loadConfigSize = $loadConfigStructSize
        }

        # Build 3-level .rsrc tree at RVA 0x2000.
        $rsrcVa = [int64]0x2000
        $rsrcRawOff = $rdataRawOff + $rdataRawSize
        $types = @()
        $iconResources = @()
        $groupResources = @()
        $nextIconId = 1
        if ($IncludeActiveIcon) {
            $activeIds = @(for ($k = 0; $k -lt $ActiveIconFrames; $k++) {
                $id = $nextIconId
                $nextIconId += 1
                $id
            })
            foreach ($id in $activeIds) {
                $iconResources += @{ Id = $id; Payload = [byte[]]@(0x00, 0x00, 0x01, 0x00) }
            }
            $groupResources += @{ Id = 1; Payload = (New-SyntheticGroupIconPayload $activeIds) }
        }
        if ($IncludePausedIcon) {
            $pausedIds = @(for ($k = 0; $k -lt $PausedIconFrames; $k++) {
                $id = $nextIconId
                $nextIconId += 1
                $id
            })
            foreach ($id in $pausedIds) {
                $iconResources += @{ Id = $id; Payload = [byte[]]@(0x00, 0x00, 0x01, 0x00) }
            }
            $groupResources += @{ Id = 2; Payload = (New-SyntheticGroupIconPayload $pausedIds) }
        }
        if ($iconResources.Count -gt 0) {
            $types += @{ TypeId = 3; Items = $iconResources }
        }
        if ($groupResources.Count -gt 0) {
            $types += @{ TypeId = 14; Items = $groupResources }
        }
        if ($IncludeManifest) {
            $types += @{ TypeId = 24; Items = @(@{ Id = 1; Payload = [System.Text.Encoding]::UTF8.GetBytes($ManifestXml) }) }
        }

        $rsrcRva = [int64]0
        $rsrcSize = [int64]0
        $rsrcBuf = New-Object byte[] 0x200
        if ($types.Count -gt 0) {
            $cursor = 16 + ($types.Count * 8)
            $level2Offsets = @()
            foreach ($t in $types) {
                $level2Offsets += $cursor
                $cursor += 16 + ($t.Items.Count * 8)
            }
            $level3Offsets = @()
            foreach ($t in $types) {
                $itemL3 = @()
                foreach ($item in $t.Items) {
                    $itemL3 += $cursor
                    $cursor += 24  # 16-byte dir + 1 8-byte lang entry
                }
                $level3Offsets += , $itemL3
            }
            $dataEntryOffsets = @()
            foreach ($t in $types) {
                $itemDE = @()
                foreach ($item in $t.Items) {
                    $itemDE += $cursor
                    $cursor += 16
                }
                $dataEntryOffsets += , $itemDE
            }
            $payloadOffsets = @()
            foreach ($t in $types) {
                $itemPL = @()
                foreach ($item in $t.Items) {
                    if (($cursor % 4) -ne 0) {
                        $cursor += 4 - ($cursor % 4)
                    }
                    $itemPL += $cursor
                    $cursor += ([byte[]]$item.Payload).Length
                }
                $payloadOffsets += , $itemPL
            }
            $rsrcRawSize = [int]([Math]::Ceiling($cursor / 512.0) * 512)
            $rsrcBuf = New-Object byte[] $rsrcRawSize
            $rsrcRva = $rsrcVa
            $rsrcSize = $cursor

            # Level 1 directory
            Write-PeUInt16 $rsrcBuf 14 $types.Count
            for ($ti = 0; $ti -lt $types.Count; $ti++) {
                $eOff = 16 + ($ti * 8)
                Write-PeUInt32 $rsrcBuf $eOff $types[$ti].TypeId
                Write-PeUInt32 $rsrcBuf ($eOff + 4) ($peHighBit -bor $level2Offsets[$ti])

                # Level 2 directory
                $l2 = $level2Offsets[$ti]
                $items = @($types[$ti].Items)
                Write-PeUInt16 $rsrcBuf ($l2 + 14) $items.Count
                for ($ii = 0; $ii -lt $items.Count; $ii++) {
                    $iOff = $l2 + 16 + ($ii * 8)
                    Write-PeUInt32 $rsrcBuf $iOff $items[$ii].Id
                    Write-PeUInt32 $rsrcBuf ($iOff + 4) ($peHighBit -bor $level3Offsets[$ti][$ii])

                    # Level 3 directory (language 0x0409)
                    $l3 = $level3Offsets[$ti][$ii]
                    Write-PeUInt16 $rsrcBuf ($l3 + 14) 1
                    Write-PeUInt32 $rsrcBuf ($l3 + 16) 0x0409
                    Write-PeUInt32 $rsrcBuf ($l3 + 20) $dataEntryOffsets[$ti][$ii]

                    # IMAGE_RESOURCE_DATA_ENTRY
                    $de = $dataEntryOffsets[$ti][$ii]
                    $plOff = $payloadOffsets[$ti][$ii]
                    $plBytes = [byte[]]$items[$ii].Payload
                    Write-PeUInt32 $rsrcBuf $de ($rsrcVa + $plOff)
                    Write-PeUInt32 $rsrcBuf ($de + 4) $plBytes.Length
                    [System.Array]::Copy($plBytes, 0, $rsrcBuf, $plOff, $plBytes.Length)
                }
            }
        }

        $totalSize = $rsrcRawOff + $rsrcBuf.Length
        $image = New-Object byte[] $totalSize

        # DOS Header
        Write-PeUInt16 $image 0 0x5A4D
        Write-PeUInt32 $image 0x3C 0x80

        # PE Signature & COFF Header (x64, 2 sections, executable)
        $peOff = 0x80
        Write-PeUInt32 $image $peOff 0x00004550
        $coffOff = $peOff + 4
        Write-PeUInt16 $image $coffOff 0x8664
        Write-PeUInt16 $image ($coffOff + 2) 2
        Write-PeUInt16 $image ($coffOff + 16) 240
        Write-PeUInt16 $image ($coffOff + 18) 0x0022

        # PE32+ Optional Header
        $optOff = $coffOff + 20
        Write-PeUInt16 $image $optOff 0x020B
        Write-PeUInt32 $image ($optOff + 60) 0x200  # SizeOfHeaders
        Write-PeUInt16 $image ($optOff + 68) 2      # IMAGE_SUBSYSTEM_WINDOWS_GUI
        Write-PeUInt16 $image ($optOff + 70) $DllCharacteristics
        Write-PeUInt32 $image ($optOff + 108) 16    # NumberOfRvaAndSizes

        $ddOff = $optOff + 112
        Write-PeUInt32 $image ($ddOff + 8) $importRva
        Write-PeUInt32 $image ($ddOff + 12) $importSize
        Write-PeUInt32 $image ($ddOff + 16) $rsrcRva
        Write-PeUInt32 $image ($ddOff + 20) $rsrcSize
        Write-PeUInt32 $image ($ddOff + 80) $loadConfigRva
        Write-PeUInt32 $image ($ddOff + 84) $loadConfigSize
        Write-PeUInt32 $image ($ddOff + 104) $DelayImportRva
        Write-PeUInt32 $image ($ddOff + 108) $DelayImportSize

        # Section Table: .rdata, .rsrc
        $sec0 = $optOff + 240
        [System.Array]::Copy([System.Text.Encoding]::ASCII.GetBytes('.rdata'), 0, $image, $sec0, 6)
        Write-PeUInt32 $image ($sec0 + 8) $rdataRawSize
        Write-PeUInt32 $image ($sec0 + 12) $rdataVa
        Write-PeUInt32 $image ($sec0 + 16) $rdataRawSize
        Write-PeUInt32 $image ($sec0 + 20) $rdataRawOff

        $sec1 = $sec0 + 40
        [System.Array]::Copy([System.Text.Encoding]::ASCII.GetBytes('.rsrc'), 0, $image, $sec1, 5)
        Write-PeUInt32 $image ($sec1 + 8) $rsrcBuf.Length
        Write-PeUInt32 $image ($sec1 + 12) $rsrcVa
        Write-PeUInt32 $image ($sec1 + 16) $rsrcBuf.Length
        Write-PeUInt32 $image ($sec1 + 20) $rsrcRawOff

        [System.Array]::Copy($rdata, 0, $image, $rdataRawOff, $rdata.Length)
        [System.Array]::Copy($rsrcBuf, 0, $image, $rsrcRawOff, $rsrcBuf.Length)

        return , $image
    }

    function Invoke-PeVerifierSelfTest {
        $tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("nocaps-pe-selftest-" + [System.Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
        try {
            $validPath = Join-Path $tempDir 'valid.exe'
            [System.IO.File]::WriteAllBytes($validPath, (New-SyntheticPeImage))
            $validInfo = Assert-NoCapsPeImage ([System.IO.File]::ReadAllBytes($validPath)) 'synthetic/valid.exe'
            if ($validInfo.Resources.GroupIcons[1].FrameCount -ne 10 -or $validInfo.Resources.GroupIcons[2].FrameCount -ne 7) {
                throw 'SelfTest failed: valid synthetic PE icon frame counts did not match 10 and 7.'
            }

            $baseManifest = [System.IO.File]::ReadAllText((Resolve-Path 'Windows/NoCaps.manifest').Path, [System.Text.Encoding]::UTF8)
            $negativeCases = @(
                @{
                    Name            = 'crt-import'
                    Args            = @{ Dlls = @('kernel32.dll', 'user32.dll', 'shell32.dll', 'advapi32.dll', 'vcruntime140.dll') }
                    ExpectedPattern = 'CRT/UCRT'
                }
                @{
                    Name            = 'static-wtsapi32'
                    Args            = @{ Dlls = @('kernel32.dll', 'user32.dll', 'shell32.dll', 'advapi32.dll', 'wtsapi32.dll') }
                    ExpectedPattern = 'unexpected DLL'
                }
                @{
                    Name            = 'missing-load-config'
                    Args            = @{ IncludeLoadConfig = $false }
                    ExpectedPattern = 'Load Config Directory'
                }
                @{
                    Name            = 'missing-dependent-load-flags'
                    Args            = @{ DependentLoadFlags = 0x0000 }
                    ExpectedPattern = 'DependentLoadFlags'
                }
                @{
                    Name            = 'missing-high-entropy-va'
                    Args            = @{ DllCharacteristics = 0x0140 }
                    ExpectedPattern = 'HIGH_ENTROPY_VA'
                }
                @{
                    Name            = 'missing-dynamic-base'
                    Args            = @{ DllCharacteristics = 0x0120 }
                    ExpectedPattern = 'DYNAMIC_BASE'
                }
                @{
                    Name            = 'missing-nx-compat'
                    Args            = @{ DllCharacteristics = 0x0060 }
                    ExpectedPattern = 'NX_COMPAT'
                }
                @{
                    Name            = 'delay-import-present'
                    Args            = @{ DelayImportRva = 0x1000; DelayImportSize = 32 }
                    ExpectedPattern = 'Delay Import Directory'
                }
                @{
                    Name            = 'missing-manifest'
                    Args            = @{ IncludeManifest = $false }
                    ExpectedPattern = 'RT_MANIFEST'
                }
                @{
                    Name            = 'bad-manifest-elevation'
                    Args            = @{ ManifestXml = $baseManifest.Replace('asInvoker', 'requireAdministrator') }
                    ExpectedPattern = 'asInvoker'
                }
                @{
                    Name            = 'missing-paused-group-icon'
                    Args            = @{ IncludePausedIcon = $false }
                    ExpectedPattern = 'RT_GROUP_ICON resource ID 2'
                }
                @{
                    Name            = 'wrong-active-icon-frame-count'
                    Args            = @{ ActiveIconFrames = 9 }
                    ExpectedPattern = 'expected 10'
                }
            )

            foreach ($case in $negativeCases) {
                $caseArgs = $case.Args
                $casePath = Join-Path $tempDir "$($case.Name).exe"
                [System.IO.File]::WriteAllBytes($casePath, (New-SyntheticPeImage @caseArgs))
                $rejected = $false
                $errorMessage = ''
                try {
                    [void](Assert-NoCapsPeImage ([System.IO.File]::ReadAllBytes($casePath)) "synthetic/$($case.Name).exe")
                } catch {
                    $rejected = $true
                    $errorMessage = $_.Exception.Message
                }
                if (-not $rejected) {
                    throw "SelfTest failed: negative case '$($case.Name)' was unexpectedly accepted."
                }
                if ($errorMessage -notmatch $case.ExpectedPattern) {
                    throw "SelfTest failed: negative case '$($case.Name)' failed with unexpected error '$errorMessage' (expected pattern '$($case.ExpectedPattern)')."
                }
            }

            Write-Output "Passed verify-windows.ps1 -SelfTest (1 positive + $($negativeCases.Count) negative synthetic PE32+ checks)."
        } finally {
            Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    if ($SelfTest) {
        Invoke-PeVerifierSelfTest
        return
    }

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

    $peBytes = [System.IO.File]::ReadAllBytes((Resolve-Path $exePath).Path)
    $peInfo = Assert-NoCapsPeImage $peBytes 'build/NoCaps.exe'
    $importedDlls = @($peInfo.ImportedDlls)
    $activeFrames = $peInfo.Resources.GroupIcons[1].FrameCount
    $pausedFrames = $peInfo.Resources.GroupIcons[2].FrameCount

    Write-Output "Verified build/NoCaps.exe PE32+ (x64, GUI, DllCharacteristics=0x$($peInfo.DllCharacteristics.ToString('X4')), DependentLoadFlags=0x$($peInfo.DependentLoadFlags.ToString('X4')), imports: $($importedDlls -join ', '), manifest=ID 1, icons=ID 1:$activeFrames/ID 2:$pausedFrames)"
} finally {
    Pop-Location
}
