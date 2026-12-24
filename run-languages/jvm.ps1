param(
    [Parameter(Mandatory)][string]$SourcePath,
    [switch]$ForceCompile
)

$context = New-RunBuildContext -SourcePath $SourcePath -WorkingDirectory (Get-Location).Path
$extension = [System.IO.Path]::GetExtension($SourcePath).ToLowerInvariant()

if ($extension -eq '.java') {
    $javacCommand = Get-Command javac -ErrorAction SilentlyContinue
    $javaCommand = Get-Command java -ErrorAction SilentlyContinue
    if (-not $javacCommand -or -not $javaCommand) {
        Write-Host 'Both javac and java must be available on PATH (install/use a JDK).' -ForegroundColor Red
        return
    }

    $javaSource = Get-Content -LiteralPath $SourcePath -Raw
    $packageMatch = [regex]::Match(
        $javaSource,
        '(?m)^\s*package\s+([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*)\s*;'
    )
    $packageName = if ($packageMatch.Success) { $packageMatch.Groups[1].Value } else { '' }
    $mainClass = if ($packageName) { "$packageName.$($context.BaseName)" } else { $context.BaseName }

    $outputDirectory = Join-Path $context.OutputDirectory "$($context.BaseName)-java-$($context.SourceId)"
    $classRelativePath = if ($packageName) {
        ($packageName.Replace('.', [System.IO.Path]::DirectorySeparatorChar) + [System.IO.Path]::DirectorySeparatorChar + "$($context.BaseName).class")
    }
    else {
        "$($context.BaseName).class"
    }
    $artifactPath = Join-Path $outputDirectory $classRelativePath
    $buildProfile = 'javac-utf8-v1'
    $compilerPath = $javacCommand.Source
    $runtimePath = $javaCommand.Source

    $compiled = Invoke-RunBuild -Context $context -BuildProfile $buildProfile -ArtifactPath $artifactPath -ForceCompile:$ForceCompile -Compile {
        param($exitCodeRef)
        if (Test-Path -LiteralPath $outputDirectory) {
            Remove-Item -LiteralPath $outputDirectory -Recurse -Force
        }
        New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
        & $compilerPath '-encoding' 'UTF-8' '-d' $outputDirectory $SourcePath
        $exitCodeRef.Value = $LASTEXITCODE
    }

    if ($compiled) {
        Write-Host "[run] $($context.BaseName)" -ForegroundColor Green
        & $runtimePath '-cp' $outputDirectory $mainClass
    }
    return
}

$kotlincCommand = Get-Command kotlinc -ErrorAction SilentlyContinue
$javaCommand = Get-Command java -ErrorAction SilentlyContinue
if (-not $kotlincCommand -or -not $javaCommand) {
    Write-Host 'Both kotlinc and java must be available on PATH (install/use a Kotlin compiler and JDK).' -ForegroundColor Red
    return
}

$artifactPath = Join-Path $context.OutputDirectory "$($context.BaseName)-kotlin-$($context.SourceId).jar"
$buildProfile = 'kotlinc-include-runtime-v1'
$compilerPath = $kotlincCommand.Source
$runtimePath = $javaCommand.Source
$compiled = Invoke-RunBuild -Context $context -BuildProfile $buildProfile -ArtifactPath $artifactPath -ForceCompile:$ForceCompile -Compile {
    param($exitCodeRef)
    & $compilerPath $SourcePath '-include-runtime' '-d' $artifactPath
    $exitCodeRef.Value = $LASTEXITCODE
}

if ($compiled) {
    Write-Host "[run] $($context.BaseName)" -ForegroundColor Green
    & $runtimePath '-jar' $artifactPath
}
