param(
    [Parameter(Mandatory)][string]$SourcePath,
    [switch]$ForceCompile,
    [ValidateSet('', 'mingw', 'msvc')][string]$Compiler = ''
)

function Get-CppRunnerConfig {
    $configuration = @{
        DefaultCompiler   = 'auto'
        PortableMsvcSetup = ''
    }
    $configurationPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'run-config.json'

    if (-not (Test-Path -LiteralPath $configurationPath -PathType Leaf)) {
        return $configuration
    }

    try {
        $loaded = Get-Content -LiteralPath $configurationPath -Raw | ConvertFrom-Json -ErrorAction Stop
        if ($loaded.defaultCompiler) {
            $candidate = ([string]$loaded.defaultCompiler).ToLowerInvariant()
            if ($candidate -in @('auto', 'mingw', 'msvc')) {
                $configuration.DefaultCompiler = $candidate
            }
            else {
                Write-Host "Invalid defaultCompiler '$candidate' in run-config.json; using auto detection." -ForegroundColor Yellow
            }
        }
        if ($null -ne $loaded.portableMsvcSetup) {
            $configuration.PortableMsvcSetup = [Environment]::ExpandEnvironmentVariables([string]$loaded.portableMsvcSetup)
        }
    }
    catch {
        Write-Host "Could not read run-config.json: $($_.Exception.Message). Using auto detection." -ForegroundColor Yellow
    }

    return $configuration
}

function Find-MsvcEnvironment {
    param([string]$PortableSetup)

    $activeCompiler = Get-Command cl.exe -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($activeCompiler) {
        return [PSCustomObject]@{
            Available = $true
            SetupPath = ''
            VisualStudioDevShell = $false
            CompilerPath = $activeCompiler.Source
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($PortableSetup)) {
        if (Test-Path -LiteralPath $PortableSetup -PathType Leaf) {
            return [PSCustomObject]@{
                Available = $true
                SetupPath = $PortableSetup
                VisualStudioDevShell = $false
                CompilerPath = ''
            }
        }
        Write-Host "Configured portable MSVC setup script not found: $PortableSetup" -ForegroundColor Yellow
    }

    $vswherePath = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path -LiteralPath $vswherePath -PathType Leaf) {
        $installationPath = & $vswherePath -latest -products '*' `
            -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
            -property installationPath 2>$null | Select-Object -First 1

        if ($installationPath) {
            $devShellPath = Join-Path $installationPath 'Common7\Tools\VsDevCmd.bat'
            if (Test-Path -LiteralPath $devShellPath -PathType Leaf) {
                return [PSCustomObject]@{
                    Available = $true
                    SetupPath = $devShellPath
                    VisualStudioDevShell = $true
                    CompilerPath = ''
                }
            }
        }
    }

    # Fallback for Visual Studio / Build Tools installations without vswhere.
    $visualStudioRoots = @(
        (Join-Path $env:ProgramFiles 'Microsoft Visual Studio'),
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio')
    ) | Where-Object { Test-Path -LiteralPath $_ -PathType Container }

    foreach ($root in $visualStudioRoots) {
        foreach ($year in (Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            foreach ($edition in (Get-ChildItem -LiteralPath $year.FullName -Directory -ErrorAction SilentlyContinue)) {
                $devShellPath = Join-Path $edition.FullName 'Common7\Tools\VsDevCmd.bat'
                if (Test-Path -LiteralPath $devShellPath -PathType Leaf) {
                    return [PSCustomObject]@{
                        Available = $true
                        SetupPath = $devShellPath
                        VisualStudioDevShell = $true
                        CompilerPath = ''
                    }
                }
            }
        }
    }

    return [PSCustomObject]@{
        Available = $false
        SetupPath = ''
        VisualStudioDevShell = $false
        CompilerPath = ''
    }
}

function Enable-MsvcEnvironment {
    param([Parameter(Mandatory)]$MsvcEnvironment)

    $compiler = Get-Command cl.exe -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($compiler) {
        return $compiler.Source
    }

    if (-not $MsvcEnvironment.SetupPath) {
        Write-Host 'MSVC was detected but cl.exe is not available in this PowerShell environment.' -ForegroundColor Red
        return $null
    }

    if ($MsvcEnvironment.VisualStudioDevShell) {
        $command = 'call "{0}" -arch=x64 -host_arch=x64 >nul && set' -f $MsvcEnvironment.SetupPath
    }
    else {
        $command = 'call "{0}" >nul && set' -f $MsvcEnvironment.SetupPath
    }

    $environmentOutput = & $env:ComSpec /d /c $command
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        Write-Host "MSVC environment initialization failed (exit code $exitCode)." -ForegroundColor Red
        return $null
    }

    foreach ($line in $environmentOutput) {
        if ($line -match '^([^=]+)=(.*)$') {
            [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2], 'Process')
        }
    }

    $compiler = Get-Command cl.exe -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $compiler) {
        Write-Host 'MSVC environment loaded, but cl.exe was not found.' -ForegroundColor Red
        return $null
    }

    return $compiler.Source
}

$config = Get-CppRunnerConfig
$extension = [System.IO.Path]::GetExtension($SourcePath).ToLowerInvariant()
$mingwName = if ($extension -eq '.c') { 'gcc' } else { 'g++' }
$mingwCommand = Get-Command $mingwName -CommandType Application -ErrorAction SilentlyContinue |
    Select-Object -First 1
$msvcEnvironment = Find-MsvcEnvironment -PortableSetup $config.PortableMsvcSetup

$requestedCompiler = if ($Compiler) { $Compiler } else { $config.DefaultCompiler }
if ($requestedCompiler -eq 'auto') {
    if ($msvcEnvironment.Available) {
        $selectedCompiler = 'msvc'
    }
    elseif ($mingwCommand) {
        $selectedCompiler = 'mingw'
    }
    else {
        Write-Host 'No C/C++ compiler was detected. Install MinGW or Visual Studio Build Tools, or configure portableMsvcSetup in run-config.json.' -ForegroundColor Red
        return
    }
}
else {
    $selectedCompiler = $requestedCompiler
}

if ($selectedCompiler -eq 'mingw') {
    if (-not $mingwCommand) {
        Write-Host "$mingwName was not found on PATH. Install MinGW/MSYS2 or select MSVC with --compiler msvc." -ForegroundColor Red
        return
    }
    $compilerPath = $mingwCommand.Source
}
else {
    if (-not $msvcEnvironment.Available) {
        Write-Host 'MSVC was not detected. Install Visual Studio Build Tools, activate a Developer PowerShell, or set portableMsvcSetup in run-config.json.' -ForegroundColor Red
        return
    }
    $compilerPath = Enable-MsvcEnvironment -MsvcEnvironment $msvcEnvironment
    if (-not $compilerPath) {
        return
    }
}

$context = New-RunBuildContext -SourcePath $SourcePath -WorkingDirectory (Get-Location).Path
if ($selectedCompiler -eq 'mingw') {
    if ($extension -eq '.c') {
        $buildProfile = 'gcc-c17-Os-s-flto-gcsections-v1'
        $artifactPath = Join-Path $context.OutputDirectory "$($context.BaseName)-c-$($context.SourceId).exe"
        $compileArguments = @(
            '-std=c17', '-Os', '-s', '-flto',
            '-ffunction-sections', '-fdata-sections',
            '-Wl,--gc-sections',
            $SourcePath, '-o', $artifactPath
        )
    }
    else {
        $buildProfile = 'g++-c++23-Os-s-flto-gcsections-v1'
        $artifactPath = Join-Path $context.OutputDirectory "$($context.BaseName)-cpp-$($context.SourceId).exe"
        $compileArguments = @(
            '-std=c++23', '-Os', '-s', '-flto',
            '-ffunction-sections', '-fdata-sections',
            '-Wl,--gc-sections',
            $SourcePath, '-o', $artifactPath
        )
    }

    $compiled = Invoke-RunBuild -Context $context -BuildProfile $buildProfile -ArtifactPath $artifactPath -ForceCompile:$ForceCompile -Compile {
        param($exitCodeRef)
        & $compilerPath @compileArguments
        $exitCodeRef.Value = $LASTEXITCODE
    }
}
else {
    if ($extension -eq '.c') {
        $buildProfile = 'msvc-c17-O1-md-gy-gw-gl-ltcg-v1'
        $artifactPath = Join-Path $context.OutputDirectory "$($context.BaseName)-c-msvc-$($context.SourceId).exe"
        $objectPath = Join-Path $context.OutputDirectory "$($context.BaseName)-c-msvc-$($context.SourceId).obj"
        $compileArguments = @(
            '/nologo', '/std:c17', '/O1', '/MD', '/Gy', '/Gw', '/GL',
            "/Fo$objectPath", $SourcePath, "/Fe$artifactPath",
            '/link', '/LTCG', '/OPT:REF', '/OPT:ICF', '/INCREMENTAL:NO'
        )
    }
    else {
        $buildProfile = 'msvc-c++23-O1-md-ehsc-gy-gw-gl-ltcg-v1'
        $artifactPath = Join-Path $context.OutputDirectory "$($context.BaseName)-cpp-msvc-$($context.SourceId).exe"
        $objectPath = Join-Path $context.OutputDirectory "$($context.BaseName)-cpp-msvc-$($context.SourceId).obj"
        $compileArguments = @(
            '/nologo', '/std:c++23', '/O1', '/MD', '/EHsc', '/Gy', '/Gw', '/GL',
            "/Fo$objectPath", $SourcePath, "/Fe$artifactPath",
            '/link', '/LTCG', '/OPT:REF', '/OPT:ICF', '/INCREMENTAL:NO'
        )
    }

    $compiled = Invoke-RunBuild -Context $context -BuildProfile $buildProfile -ArtifactPath $artifactPath -ForceCompile:$ForceCompile -Compile {
        param($exitCodeRef)
        try {
            & $compilerPath @compileArguments | Out-Host
            $exitCodeRef.Value = $LASTEXITCODE
        }
        finally {
            if (Test-Path -LiteralPath $objectPath -PathType Leaf) {
                Remove-Item -LiteralPath $objectPath -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

if ($compiled) {
    Write-Host "[run] $($context.BaseName) ($selectedCompiler)" -ForegroundColor Green
    & $artifactPath
}
