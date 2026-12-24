param(
    [Parameter(Mandatory)][string]$SourcePath,
    [switch]$ForceCompile
)

$context = New-RunBuildContext -SourcePath $SourcePath -WorkingDirectory (Get-Location).Path
$goCommand = Get-Command go -ErrorAction SilentlyContinue
if (-not $goCommand) {
    Write-Host 'Go was not found on PATH. Install Go or add its bin directory to PATH.' -ForegroundColor Red
    return
}

$compilerPath = $goCommand.Source
$buildProfile = 'go-trimpath-strip-nocgo-v1'
$artifactPath = Join-Path $context.OutputDirectory "$($context.BaseName)-go-$($context.SourceId).exe"
$compileArguments = @(
    'build', '-trimpath', '-ldflags=-s -w',
    '-o', $artifactPath, $SourcePath
)

$compiled = Invoke-RunBuild -Context $context -BuildProfile $buildProfile -ArtifactPath $artifactPath -ForceCompile:$ForceCompile -Compile {
    param($exitCodeRef)
    $previousCgoEnabled = [Environment]::GetEnvironmentVariable('CGO_ENABLED', 'Process')
    try {
        [Environment]::SetEnvironmentVariable('CGO_ENABLED', '0', 'Process')
        & $compilerPath @compileArguments
        $exitCodeRef.Value = $LASTEXITCODE
    }
    finally {
        [Environment]::SetEnvironmentVariable('CGO_ENABLED', $previousCgoEnabled, 'Process')
    }
}

if ($compiled) {
    Write-Host "[run] $($context.BaseName)" -ForegroundColor Green
    & $artifactPath
}
