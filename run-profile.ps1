# Master dispatcher for the `run <file>` PowerShell helper.
# Language runners execute in this PowerShell process and use the current terminal.

$script:RunLanguagesDirectory = Join-Path $PSScriptRoot 'run-languages'
. (Join-Path $script:RunLanguagesDirectory 'common.ps1')

function run {
    # No param block on purpose: this lets us accept the literal GNU-style
    # option `--force-compile` as an ordinary argument in PowerShell.
    $runArgs = @($args)

    if ($runArgs.Count -lt 1 -or [string]::IsNullOrWhiteSpace([string]$runArgs[0])) {
        Write-Host 'Usage: run <file> [--force-compile] [--compiler mingw|msvc]' -ForegroundColor Cyan
        return
    }

    $sourceArgument = [string]$runArgs[0]
    $forceCompile = $false
    $compilerOverride = ''

    for ($i = 1; $i -lt $runArgs.Count; $i++) {
        $option = [string]$runArgs[$i]

        if ($option -eq '--force-compile') {
            $forceCompile = $true
        }
        elseif ($option -eq '--compiler') {
            if ($i + 1 -ge $runArgs.Count) {
                Write-Host 'Missing compiler name after --compiler. Choose mingw or msvc.' -ForegroundColor Red
                return
            }

            $i++
            $compilerOverride = ([string]$runArgs[$i]).ToLowerInvariant()
            if ($compilerOverride -notin @('mingw', 'msvc')) {
                Write-Host "Unknown C/C++ compiler: $compilerOverride. Choose mingw or msvc." -ForegroundColor Red
                return
            }
        }
        elseif ($option -match '^--compiler=(.*)$') {
            $compilerOverride = $Matches[1].ToLowerInvariant()
            if ($compilerOverride -notin @('mingw', 'msvc')) {
                Write-Host "Unknown C/C++ compiler: $compilerOverride. Choose mingw or msvc." -ForegroundColor Red
                return
            }
        }
        else {
            Write-Host "Unknown option: $option" -ForegroundColor Red
            Write-Host 'Supported options: --force-compile, --compiler mingw|msvc' -ForegroundColor DarkGray
            return
        }
    }

    if (-not (Test-Path -LiteralPath $sourceArgument -PathType Leaf)) {
        Write-Host "File not found: $sourceArgument" -ForegroundColor Red
        return
    }

    $sourcePath = (Resolve-Path -LiteralPath $sourceArgument).Path
    $extension = [System.IO.Path]::GetExtension($sourcePath).ToLowerInvariant()
    $runnerName = switch ($extension) {
        { $_ -in '.c', '.cpp' } { 'c-cpp.ps1'; break }
        { $_ -in '.java', '.kt' } { 'jvm.ps1'; break }
        '.go' { 'go.ps1'; break }
        '.rs' { 'rust.ps1'; break }
        '.cs' { 'csharp.ps1'; break }
        { $_ -in '.py', '.js', '.lua' } { 'interpreted.ps1'; break }
        default { $null }
    }

    if (-not $runnerName) {
        Write-Host "Unsupported file type: $extension" -ForegroundColor Red
        Write-Host 'Supported extensions: .c, .cpp, .java, .kt, .go, .rs, .cs, .py, .js, .lua' -ForegroundColor DarkGray
        return
    }

    if ($compilerOverride -and $extension -notin @('.c', '.cpp')) {
        Write-Host '--compiler can only be used with .c and .cpp files.' -ForegroundColor Red
        return
    }

    $runnerPath = Join-Path $script:RunLanguagesDirectory $runnerName
    if (-not (Test-Path -LiteralPath $runnerPath -PathType Leaf)) {
        Write-Host "Language runner not found: $runnerPath" -ForegroundColor Red
        return
    }

    if ($runnerName -eq 'c-cpp.ps1') {
        & $runnerPath -SourcePath $sourcePath -ForceCompile:$forceCompile -Compiler $compilerOverride
    }
    else {
        & $runnerPath -SourcePath $sourcePath -ForceCompile:$forceCompile
    }
}
