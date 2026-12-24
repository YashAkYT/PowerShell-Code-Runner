param(
    [Parameter(Mandatory)][string]$SourcePath,
    [switch]$ForceCompile
)

$context = New-RunBuildContext -SourcePath $SourcePath -WorkingDirectory (Get-Location).Path
$rustcCommand = Get-Command rustc -ErrorAction SilentlyContinue
if (-not $rustcCommand) {
    Write-Host 'rustc was not found on PATH. Install Rust with rustup and ensure the toolchain bin directory is on PATH.' -ForegroundColor Red
    return
}

$compilerPath = $rustcCommand.Source
$buildProfile = 'rustc-edition2021-opt2-stripsymbols-v1'
$artifactPath = Join-Path $context.OutputDirectory "$($context.BaseName)-rs-$($context.SourceId).exe"
$compileArguments = @(
    '--edition=2021',
    '-C', 'opt-level=2',
    '-C', 'strip=symbols',
    $SourcePath, '-o', $artifactPath
)

$compiled = Invoke-RunBuild -Context $context -BuildProfile $buildProfile -ArtifactPath $artifactPath -ForceCompile:$ForceCompile -CompileFailureHint 'The default Windows Rust MSVC target needs the MSVC linker. A GNU Rust target can use a MinGW toolchain instead.' -Compile {
    param($exitCodeRef)
    & $compilerPath @compileArguments
    $exitCodeRef.Value = $LASTEXITCODE
}

if (-not $compiled) {
    return
}

Write-Host "[run] $($context.BaseName)" -ForegroundColor Green
& $artifactPath
