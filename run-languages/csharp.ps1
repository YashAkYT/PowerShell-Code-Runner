param(
    [Parameter(Mandatory)][string]$SourcePath,
    [switch]$ForceCompile
)

$context = New-RunBuildContext -SourcePath $SourcePath -WorkingDirectory (Get-Location).Path
$dotnetCommand = Get-Command dotnet -ErrorAction SilentlyContinue
if (-not $dotnetCommand) {
    Write-Host '.NET SDK was not found on PATH. Install the .NET 10 SDK or later for single-file C# support.' -ForegroundColor Red
    return
}

$compilerPath = $dotnetCommand.Source
$runtimePath = $dotnetCommand.Source
$buildProfile = 'dotnet-filebased-release-managed-v1'
$outputDirectory = Join-Path $context.OutputDirectory "$($context.BaseName)-cs-$($context.SourceId)"
$artifactPath = Join-Path $outputDirectory "$($context.BaseName).dll"
$compileArguments = @(
    'build', $SourcePath,
    '--configuration', 'Release',
    '--output', $outputDirectory,
    '-p:PublishAot=false'
)

$compiled = Invoke-RunBuild -Context $context -BuildProfile $buildProfile -ArtifactPath $artifactPath -ForceCompile:$ForceCompile -CompileFailureHint 'Single-file C# builds require the .NET 10 SDK or later. Check with: dotnet --list-sdks' -MissingArtifactHint "Expected C# assembly: $artifactPath" -Compile {
    param($exitCodeRef)
    if (Test-Path -LiteralPath $outputDirectory) {
        Remove-Item -LiteralPath $outputDirectory -Recurse -Force
    }
    New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
    & $compilerPath @compileArguments
    $exitCodeRef.Value = $LASTEXITCODE
}

if (-not $compiled) {
    return
}

Write-Host "[run] $($context.BaseName)" -ForegroundColor Green
& $runtimePath $artifactPath
