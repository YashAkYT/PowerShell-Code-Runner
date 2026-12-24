param(
    [Parameter(Mandatory)][string]$SourcePath,
    [switch]$ForceCompile
)

$extension = [System.IO.Path]::GetExtension($SourcePath).ToLowerInvariant()
$runtimeName = switch ($extension) {
    '.py'  { 'python' }
    '.js'  { 'node' }
    '.lua' { 'lua' }
}

$runtimeCommand = Get-Command $runtimeName -ErrorAction SilentlyContinue
if (-not $runtimeCommand) {
    $installHint = switch ($extension) {
        '.py'  { 'Python was not found on PATH. Activate your venv or install Python.' }
        '.js'  { 'Node.js was not found on PATH. Install Node.js or add its install directory to PATH.' }
        '.lua' { 'Lua was not found on PATH. Install the Lua interpreter and add its directory to PATH.' }
    }
    Write-Host $installHint -ForegroundColor Red
    return
}

Write-Host "[run] $SourcePath" -ForegroundColor Green
& $runtimeCommand.Source $SourcePath
