function New-RunBuildContext {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$WorkingDirectory
    )

    $outputDirectory = Join-Path $WorkingDirectory '.out'
    New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null

    $cachePath = Join-Path $outputDirectory 'hashes.json'
    $cache = @{}

    if (Test-Path -LiteralPath $cachePath -PathType Leaf) {
        try {
            $loadedCache = Get-Content -LiteralPath $cachePath -Raw | ConvertFrom-Json -AsHashtable -ErrorAction Stop
            if ($null -ne $loadedCache) {
                $cache = $loadedCache
            }
        }
        catch {
            Write-Host '[cache] Could not read hashes.json; rebuilding the cache.' -ForegroundColor Yellow
            $cache = @{}
        }
    }

    $cacheKey = $SourcePath.ToLowerInvariant()
    $pathBytes = [System.Text.Encoding]::UTF8.GetBytes($cacheKey)
    $pathDigest = [System.Security.Cryptography.SHA256]::HashData($pathBytes)
    $sourceId = ([System.Convert]::ToHexString($pathDigest)).Substring(0, 8).ToLowerInvariant()

    return @{
        SourcePath       = $SourcePath
        BaseName         = [System.IO.Path]::GetFileNameWithoutExtension($SourcePath)
        OutputDirectory  = $outputDirectory
        CachePath        = $cachePath
        Cache            = $cache
        CacheKey         = $cacheKey
        SourceHash       = (Get-FileHash -LiteralPath $SourcePath -Algorithm SHA256).Hash
        SourceId         = $sourceId
    }
}

function Invoke-RunBuild {
    param(
        [Parameter(Mandatory)][hashtable]$Context,
        [Parameter(Mandatory)][string]$BuildProfile,
        [Parameter(Mandatory)][string]$ArtifactPath,
        [Parameter(Mandatory)][scriptblock]$Compile,
        [string]$CompileFailureHint,
        [string]$MissingArtifactHint,
        [switch]$ForceCompile
    )

    $cacheEntry = $Context.Cache[$Context.CacheKey]
    $cacheIsValid = $false
    if (-not $ForceCompile -and $null -ne $cacheEntry) {
        if (
            $cacheEntry.hash -eq $Context.SourceHash -and
            $cacheEntry.profile -eq $BuildProfile -and
            (Test-Path -LiteralPath $ArtifactPath -PathType Leaf)
        ) {
            $cacheIsValid = $true
        }
    }

    if ($cacheIsValid) {
        Write-Host '[cache] Source unchanged; skipping compilation.' -ForegroundColor DarkCyan
        return $true
    }

    if ($ForceCompile) {
        Write-Host '[build] Forced recompilation.' -ForegroundColor Yellow
    }
    else {
        Write-Host '[build] Compiling...' -ForegroundColor Cyan
    }

    $compileExitCode = -1
    & $Compile ([ref]$compileExitCode)

    if ($compileExitCode -ne 0) {
        Write-Host "[build] Compilation failed (exit code $compileExitCode)." -ForegroundColor Red
        if ($CompileFailureHint) {
            Write-Host $CompileFailureHint -ForegroundColor DarkYellow
        }
        return $false
    }

    if (-not (Test-Path -LiteralPath $ArtifactPath -PathType Leaf)) {
        Write-Host '[build] Compiler returned success, but the expected output was not found.' -ForegroundColor Red
        if ($MissingArtifactHint) {
            Write-Host $MissingArtifactHint -ForegroundColor DarkYellow
        }
        return $false
    }

    $Context.Cache[$Context.CacheKey] = [ordered]@{
        hash       = $Context.SourceHash
        profile    = $BuildProfile
        artifact   = $ArtifactPath
        compiledAt = (Get-Date).ToString('o')
    }

    try {
        $Context.Cache | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $Context.CachePath -Encoding utf8
    }
    catch {
        Write-Host "[cache] Could not save cache: $($_.Exception.Message)" -ForegroundColor Yellow
    }

    return $true
}
