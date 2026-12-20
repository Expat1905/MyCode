<#
.SYNOPSIS
  Append searchable words (places, people) from digiKam tags to JPEG file names.

.DESCRIPTION
  Reads the hierarchical digiKam tag list (XMP-digiKam:TagsList) with ExifTool,
  builds words from Places/* and People/* tags, and appends any that are not
  already in the file name. Existing text in the name is never removed.
  Dry run by default: nothing is renamed unless you pass -Apply.

.EXAMPLE
  .\Rename-FromTags.ps1 -Path "D:\Photos Working\RenameTest"
  .\Rename-FromTags.ps1 -Path "D:\Photos Working\RenameTest" -Apply

.NOTES
  Requires exiftool on PATH. Run on copies first, then rescan in digiKam.
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [switch]$Apply
)

# ---------------- Settings ----------------
$FirstNamesOnly = $true     # People/Andy Burbidge -> Andy
$IncludeState   = $true     # Places/US/Michigan/Travers City -> Travers City MI
$MaxPeople      = 5         # more than this many people -> the word "Group"
$MaxNameLength  = 120       # cap on the file name length, without extension
$StateAbbrev    = @{ Michigan = 'MI'; Ontario = 'ON'; Florida = 'FL' }
# ------------------------------------------

if (-not (Get-Command exiftool -ErrorAction SilentlyContinue)) {
    throw "exiftool was not found on PATH."
}

$json = & exiftool -j -r -ext jpg -ext jpeg '-XMP-digiKam:TagsList' $Path | ConvertFrom-Json

$results = foreach ($item in $json) {
    $tags = @($item.TagsList) | Where-Object { $_ }
    if (-not $tags) { continue }
    if ($item.SourceFile -match '/\.dtrash/') { continue }

    $file  = Get-Item -LiteralPath $item.SourceFile
    $words = New-Object System.Collections.Generic.List[string]

    # Places: leaf name, plus state abbreviation if the path has one
    foreach ($t in ($tags | Where-Object { $_ -like 'Places/*' })) {
        $parts = $t -split '/'
        $words.Add($parts[-1])
        if ($IncludeState -and $parts.Count -ge 4) {
            $state = $parts[2]
            if ($StateAbbrev.ContainsKey($state)) { $state = $StateAbbrev[$state] }
            $words.Add($state)
        }
    }

    # People
    $people = @($tags | Where-Object { $_ -like 'People/*' } | ForEach-Object { ($_ -split '/')[-1] })
    if ($people.Count -gt $MaxPeople) { $people = @('Group') }
    foreach ($p in $people) {
        if ($FirstNamesOnly) { $words.Add(($p -split ' ')[0]) } else { $words.Add($p) }
    }

    # Append words that are not already in the name
    $base = $file.BaseName
    $new  = $base
    foreach ($w in ($words | Select-Object -Unique)) {
        $pattern = '(?i)(^|\s)' + [regex]::Escape($w) + '(\s|$)'
        if ($new -notmatch $pattern) { $new += " $w" }
    }

    # Clean up
    $new = ($new -replace '[\\/:*?"<>|]', '') -replace '\s+', ' '
    if ($new.Length -gt $MaxNameLength) { $new = $new.Substring(0, $MaxNameLength).Trim() }
    if ($new -eq $base) { continue }

    $target = Join-Path $file.DirectoryName ($new + $file.Extension)
    $status = 'rename'
    if (Test-Path -LiteralPath $target) { $status = 'SKIP: target exists' }

    [pscustomobject]@{
        Old    = $file.Name
        New    = $new + $file.Extension
        Status = $status
        Full   = $file.FullName
        Target = $target
    }
}

if (-not $results) { Write-Host "Nothing to rename."; return }

$results | Format-Table Old, New, Status -AutoSize -Wrap

if ($Apply) {
    foreach ($r in ($results | Where-Object { $_.Status -eq 'rename' })) {
        Rename-Item -LiteralPath $r.Full -NewName (Split-Path $r.Target -Leaf)
    }
    Write-Host "Renamed $(@($results | Where-Object { $_.Status -eq 'rename' }).Count) file(s). Now rescan in digiKam."
}
else {
    Write-Host "Dry run only. Re-run with -Apply to rename."
}
