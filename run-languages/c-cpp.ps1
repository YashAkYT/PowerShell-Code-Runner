param(
    [Parameter(Mandatory)][string]$SourcePath,
    [switch]$ForceCompile
)

$context = New-RunBuildContext -SourcePath $SourcePath -WorkingDirectory (Get-Location).Path
$extension = [System.IO.Path]::GetExtension($SourcePath).ToLowerInvariant()
$compilerName = if ($extension -eq '.c') { 'gcc' } else { 'g++' }
$compilerCommand = Get-Command $compilerName -ErrorAction SilentlyContinue

if (-not $compilerCommand) {
    if ($extension -eq '.c') {
        Write-Host 'gcc was not found on PATH. Add your MSYS2 UCRT64 bin folder to PATH.' -ForegroundColor Red
    }
    else {
        Write-Host 'g++ was not found on PATH. Add your MSYS2 UCRT64 bin folder to PATH.' -ForegroundColor Red
    }
    return
}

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

$compilerPath = $compilerCommand.Source
$compiled = Invoke-RunBuild -Context $context -BuildProfile $buildProfile -ArtifactPath $artifactPath -ForceCompile:$ForceCompile -Compile {
    param($exitCodeRef)
    & $compilerPath @compileArguments
    $exitCodeRef.Value = $LASTEXITCODE
}

if ($compiled) {
    Write-Host "[run] $($context.BaseName)" -ForegroundColor Green
    & $artifactPath
}
