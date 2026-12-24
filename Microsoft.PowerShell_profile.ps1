function Find-GameSave {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$SearchTerm
    )

    $TargetPaths = @(
        [Environment]::GetFolderPath('MyDocuments'),
        "$env:APPDATA",
        "$env:LOCALAPPDATA",
        "$env:USERPROFILE\Saved Games",
        "C:\Users\Public\Documents",
        "C:\Program Files (x86)\Steam\userdata"
    ) | Where-Object { Test-Path $_ }

    Write-Host "Searching for '$SearchTerm' in save directories..." -ForegroundColor Cyan

    $Count = 0

    Get-ChildItem -Path $TargetPaths -Recurse -Include "*$SearchTerm*" -ErrorAction SilentlyContinue |
        Where-Object { $_.PSIsContainer } |
        ForEach-Object {
            $Count++
            Write-Host $_.FullName -ForegroundColor Green
        }

    if ($Count -eq 0) {
        Write-Host "No matching directories found for '$SearchTerm'." -ForegroundColor Yellow
    } else {
        Write-Host "Found $Count directory(ies)." -ForegroundColor Green
    }
}

Set-Alias -Name findsave -Value Find-GameSave

function Get-FolderSize {
    [CmdletBinding()]
    param (
        [Parameter(Position = 0, ValueFromPipeline = $true)]
        [string]$Path = ".",

        [Alias("s")]
        [switch]$Subfolders
    )

    $ResolvedPath = (Resolve-Path $Path -ErrorAction SilentlyContinue).Path
    if (-not $ResolvedPath) {
        Write-Host "Path not found: $Path" -ForegroundColor Red
        return
    }

    if ($Subfolders) {
        Write-Host "Scanning subdirectories in: $ResolvedPath..." -ForegroundColor Cyan
        $Dirs = Get-ChildItem -Path $ResolvedPath -Directory -Force -ErrorAction SilentlyContinue

        $Results = foreach ($dir in $Dirs) {
            # Adding -Force here ensures hidden .fdmdownload files are counted
            $Measure = Get-ChildItem -Path $dir.FullName -Recurse -File -Force -ErrorAction SilentlyContinue |
                Measure-Object -Property Length -Sum

            $Bytes = if ($Measure.Sum) { $Measure.Sum } else { 0 }
            $FormattedSize = switch ($Bytes) {
                { $_ -ge 1TB } { "{0:N2} TB" -f ($_ / 1TB); break }
                { $_ -ge 1GB } { "{0:N2} GB" -f ($_ / 1GB); break }
                { $_ -ge 1MB } { "{0:N2} MB" -f ($_ / 1MB); break }
                { $_ -ge 1KB } { "{0:N2} KB" -f ($_ / 1KB); break }
                default        { "$_ Bytes" }
            }

            [PSCustomObject]@{
                Folder    = $dir.Name
                Size      = $FormattedSize
                SizeBytes = $Bytes
                Files     = $Measure.Count
            }
        }

        $Results | Sort-Object SizeBytes -Descending | Select-Object Folder, Size, Files
    }
    else {
        $Measure = Get-ChildItem -Path $ResolvedPath -Recurse -File -Force -ErrorAction SilentlyContinue |
            Measure-Object -Property Length -Sum

        $Bytes = if ($Measure.Sum) { $Measure.Sum } else { 0 }
        $FormattedSize = switch ($Bytes) {
            { $_ -ge 1TB } { "{0:N2} TB" -f ($_ / 1TB); break }
            { $_ -ge 1GB } { "{0:N2} GB" -f ($_ / 1GB); break }
            { $_ -ge 1MB } { "{0:N2} MB" -f ($_ / 1MB); break }
            { $_ -ge 1KB } { "{0:N2} KB" -f ($_ / 1KB); break }
            default        { "$_ Bytes" }
        }

        [PSCustomObject]@{
            Path  = $ResolvedPath
            Size  = $FormattedSize
            Files = $Measure.Count
        }
    }
}

# Set aliases for quick usage
Set-Alias -Name foldersize -Value Get-FolderSize
Set-Alias -Name du -Value Get-FolderSize


function Share-Folder {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [string]$Path = ".",

        [Alias("p")]
        [int]$Port = 8080
    )

    # Use --upload-files (or -u) and -q for QR code
    miniserve $Path --port $Port --upload-files --qrcode --zip
}

Set-Alias drop Share-Folder




function smartmpv {
    # Usage: smartmpv "video.mkv" [additional mpv arguments]

    if ($args.Count -lt 1) {
        Write-Host 'Usage: smartmpv <video-file> [mpv arguments]' -ForegroundColor Yellow
        return
    }

    $inputPath = [string]$args[0]
    $extraArgs = @()

    if ($args.Count -gt 1) {
        $extraArgs = @($args | Select-Object -Skip 1)
    }

    # Locate mpv.exe
    $mpvCommand = Get-Command mpv.exe -CommandType Application -ErrorAction Stop |
        Select-Object -First 1
    $mpvPath = $mpvCommand.Source

    # Locate ffprobe.exe (PATH or next to mpv.exe)
    $ffprobeCommand = Get-Command ffprobe.exe -CommandType Application `
        -ErrorAction SilentlyContinue | Select-Object -First 1

    if ($ffprobeCommand) {
        $ffprobePath = $ffprobeCommand.Source
    }
    else {
        $candidate = Join-Path (Split-Path $mpvPath) 'ffprobe.exe'

        if (Test-Path -LiteralPath $candidate) {
            $ffprobePath = $candidate
        }
        else {
            Write-Error 'ffprobe.exe not found. Install FFmpeg and add ffprobe.exe to PATH, or place it beside mpv.exe.'
            return
        }
    }

    # Resolve local file paths; preserve network URLs
    $isUrl = $inputPath -match '^[a-zA-Z][a-zA-Z0-9+.-]*://'

    if (-not $isUrl) {
        try {
            $inputPath = (Resolve-Path -LiteralPath $inputPath -ErrorAction Stop).ProviderPath
        }
        catch {
            Write-Error "Cannot find input: $inputPath"
            return
        }
    }

    # Detect AC power
    $onAC = $false

    try {
        if (-not ('System.Windows.Forms.SystemInformation' -as [type])) {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        }

        $powerLine = [System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus
        $onAC = $powerLine.ToString() -eq 'Online'
    }
    catch {
        try {
            $battery = Get-CimInstance -Namespace root\wmi `
                -ClassName BatteryStatus -ErrorAction Stop |
                Select-Object -First 1

            $onAC = [bool]$battery.PowerOnline
        }
        catch {
            Write-Warning 'Could not determine AC power state. Treating system as on battery.'
        }
    }

    # Probe the first video stream
    $codec = $null
    $width = 0
    $height = 0
    $hasVideo = $false
    $probeSucceeded = $false

    $probeArgs = @(
        '-v', 'error',
        '-select_streams', 'v:0',
        '-show_entries', 'stream=codec_name,width,height',
        '-of', 'json',
        $inputPath
    )

    $probeOutput = & $ffprobePath @probeArgs 2>$null
    $probeExitCode = $LASTEXITCODE

    if ($probeExitCode -eq 0) {
        try {
            $probeText = $probeOutput -join "`n"
            $probe = $probeText | ConvertFrom-Json -ErrorAction Stop
            $probeSucceeded = $true

            $video = $probe.streams | Select-Object -First 1

            if ($null -ne $video) {
                $hasVideo = $true
                $codec = [string]$video.codec_name
                $width = [int]$video.width
                $height = [int]$video.height
            }
        }
        catch {
            $probeSucceeded = $false
        }
    }

    # Preserve existing GPU-selection rules
    $useNvidia = $false
    $reason = ''

    if ($onAC) {
        $useNvidia = $true
        $reason = 'AC power connected'
    }
    elseif (-not $probeSucceeded) {
        $useNvidia = $true
        $reason = 'Metadata unavailable (safe NVIDIA fallback)'
    }
    elseif (-not $hasVideo) {
        $reason = 'No video stream'
    }
    elseif ($codec -eq 'av1') {
        $useNvidia = $true
        $reason = 'AV1 decoding'
    }
    elseif ($width -le 0 -or $height -le 0) {
        $useNvidia = $true
        $reason = 'Unknown video dimensions'
    }
    elseif (([long]$width * [long]$height) -ge 4000000) {
        $useNvidia = $true
        $reason = "Large resolution ($width x $height)"
    }
    else {
        $reason = 'Battery mode: ordinary resolution/codec'
    }

    # Renderer is ALWAYS the AMD iGPU.
    $renderAdapter = 'AMD Radeon(TM) Graphics'

    if ($useNvidia) {
        # RTX 3050 decodes, copies frames to RAM.
        $decoder = 'nvdec-copy'
        $decoderName = 'RTX 3050 (NVDEC-copy)'
        $gpuName = 'RTX 3050 decode + Radeon render'
        $color = 'Green'
    }
    else {
        # AMD iGPU handles both decoding and rendering.
        $decoder = 'd3d11va'
        $decoderName = 'Radeon Vega 8 (D3D11VA)'
        $gpuName = 'Radeon Vega 8 (decode + render)'
        $color = 'Cyan'
    }

    $resolution = if ($hasVideo) {
        "$width x $height"
    }
    else {
        'Audio / unknown'
    }

    $pixelCount = [long]$width * [long]$height

    Write-Host "`n[smartmpv]" -ForegroundColor Magenta
    Write-Host " GPU       : $gpuName" -ForegroundColor $color
    Write-Host " Decoder   : $decoderName"
    Write-Host " Renderer  : Radeon Vega 8"
    Write-Host " Reason    : $reason"
    Write-Host " Codec     : $codec"
    Write-Host " Resolution: $resolution"

    if ($hasVideo) {
        Write-Host (" Pixels    : {0:N2} MP" -f ($pixelCount / 1000000))
    }

    Write-Host " Power     : $(if ($onAC) {'AC'} else {'Battery/unknown'})"
    Write-Host ''

    # Common rendering configuration: always AMD Radeon.
    $mpvOptions = @(
        '--vo=gpu-next',
        '--gpu-context=d3d11',
        '--gpu-api=d3d11',
        "--d3d11-adapter=$renderAdapter",
        "--hwdec=$decoder"
    )

    # Select NVIDIA CUDA device only when NVIDIA decoding is chosen.
    if ($useNvidia) {
        $mpvOptions += '--cuda-decode-device=0'
    }

    & $mpvPath @mpvOptions @extraArgs $inputPath
}


function pyvenv {
    # Find all subdirectories containing a pyvenv.cfg file (including hidden folders like .venv)
    $venvs = @(Get-ChildItem -Directory -Force | Where-Object { Test-Path (Join-Path $_.FullName "pyvenv.cfg") })

    # Helper to find the activation script (supports both Windows and Linux/macOS PowerShell)
    function Invoke-VenvActivate($venvDir) {
        $winScript = Join-Path $venvDir "Scripts\Activate.ps1"
        $unixScript = Join-Path $venvDir "bin/Activate.ps1"

        if (Test-Path $winScript) {
            & $winScript
        } elseif (Test-Path $unixScript) {
            & $unixScript
        } else {
            Write-Warning "Activation script not found in $($venvDir.Name)."
        }
    }

    if ($venvs.Count -eq 0) {
        Write-Host "No virtual environment found. Creating '.venv'..." -ForegroundColor Cyan
        python -m venv .venv
        if ($LASTEXITCODE -eq 0) {
            Invoke-VenvActivate (Get-Item -Force ".venv")
        }
    }
    elseif ($venvs.Count -eq 1) {
        Write-Host "Activating '$($venvs[0].Name)'..." -ForegroundColor Green
        Invoke-VenvActivate $venvs[0]
    }
    else {
        Write-Host "Multiple virtual environments found:" -ForegroundColor Yellow
        for ($i = 0; $i -lt $venvs.Count; $i++) {
            Write-Host "  [$($i + 1)] $($venvs[$i].Name)"
        }
        $choice = Read-Host "Select an environment (1-$($venvs.Count))"
        
        if ($choice -match '^\d+$' -and [int]$choice -ge 1 -and [int]$choice -le $venvs.Count) {
            $selected = $venvs[[int]$choice - 1]
            Write-Host "Activating '$($selected.Name)'..." -ForegroundColor Green
            Invoke-VenvActivate $selected
        } else {
            Write-Warning "Invalid selection. Aborting."
        }
    }
}



function sha256 {
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('FullName')]
        [string]$Path
    )
    process {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
            Write-Error "File not found: $Path"
            return
        }
        (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLower()
    }
}

function BackUP-Profile {
    $dest = "C:\My Programs\RandomScripts\Powershell-Profile-BackUP.txt"

    if (-not (Test-Path -LiteralPath $PROFILE)) {
        Write-Warning "Profile file not found at: $PROFILE"
        return
    }

    $destDir = Split-Path -Path $dest -Parent
    if (-not (Test-Path -LiteralPath $destDir)) {
        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
    }

    Copy-Item -LiteralPath $PROFILE -Destination $dest -Force

    if ((sha256 $PROFILE) -eq (sha256 $dest)) {
        Write-Host "Profile backed up & verified -> $dest" -ForegroundColor Green
    } else {
        Write-Warning "Backup copied, but hash verification failed!"
    }
}

function mkcd {
    param([Parameter(Mandatory, Position = 0)][string]$Path)
    New-Item -ItemType Directory -Path $Path -Force | Out-Null
    Set-Location -LiteralPath $Path
}

function port {
    param([Parameter(Mandatory, Position = 0)][int]$Port)

    $conns = Get-NetTCPConnection -LocalPort $Port -ErrorAction SilentlyContinue |
        Where-Object { $_.OwningProcess -gt 0 }

    if (-not $conns) {
        Write-Host "Nothing is using port $Port." -ForegroundColor Yellow
        return
    }

    $conns | Select-Object LocalAddress, LocalPort, State,
        @{ Name = 'PID'; Expression = { $_.OwningProcess } },
        @{ Name = 'Process'; Expression = { (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName } } |
        Format-Table -AutoSize
}

function killport {
    param([Parameter(Mandatory, Position = 0)][int]$Port)

    $procIds = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue |
        Where-Object { $_.OwningProcess -gt 0 } |
        Select-Object -ExpandProperty OwningProcess -Unique

    if (-not $procIds) {
        Write-Host "No listening process found on port $Port." -ForegroundColor Yellow
        return
    }

    foreach ($procId in $procIds) {
        $proc = Get-Process -Id $procId -ErrorAction SilentlyContinue
        $name = if ($proc) { $proc.ProcessName } else { "Unknown" }
        Stop-Process -Id $procId -Force -ErrorAction Stop
        Write-Host "Killed '$name' (PID $procId) on port $Port." -ForegroundColor Green
    }
}



function vbitrate {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('FullName')]
        [string]$Path
    )

    process {
        # Resolve input file
        try {
            $file = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath
        }
        catch {
            Write-Error "File not found: $Path"
            return
        }

        # Locate ffprobe
        $ffprobe = Get-Command ffprobe.exe -CommandType Application `
            -ErrorAction SilentlyContinue | Select-Object -First 1

        if ($ffprobe) {
            $ffprobePath = $ffprobe.Source
        }
        else {
            $mpv = Get-Command mpv.exe -CommandType Application `
                -ErrorAction SilentlyContinue | Select-Object -First 1

            if ($mpv) {
                $candidate = Join-Path (Split-Path $mpv.Source) 'ffprobe.exe'
            }
            else {
                $candidate = 'C:\Program Files\MPV Player\ffprobe.exe'
            }

            if (Test-Path -LiteralPath $candidate) {
                $ffprobePath = $candidate
            }
            else {
                Write-Error 'ffprobe.exe not found.'
                return
            }
        }

        Write-Host "Analyzing: $(Split-Path -Leaf $file)" -ForegroundColor Cyan

        # Extract first video stream and its packets
        $probeArgs = @(
            '-v', 'error',
            '-select_streams', 'v:0',
            '-show_streams',
            '-show_packets',
            '-show_format',
            '-show_entries',
            'stream=codec_name,width,height,duration:packet=pts_time,dts_time,duration_time,size:format=duration',
            '-of', 'json',
            $file
        )

        $raw = & $ffprobePath @probeArgs 2>$null
        $exitCode = $LASTEXITCODE

        if ($exitCode -ne 0) {
            Write-Error 'FFprobe failed to analyze the file.'
            return
        }

        try {
            $data = ($raw -join "`n") | ConvertFrom-Json -ErrorAction Stop
        }
        catch {
            Write-Error 'Could not parse FFprobe output.'
            return
        }

        $video = @($data.streams)[0]

        if ($null -eq $video) {
            Write-Error 'No video stream found.'
            return
        }

        # Parse packet information using invariant decimal notation
        $culture = [Globalization.CultureInfo]::InvariantCulture
        $style = [Globalization.NumberStyles]::Float
        $packetList = [System.Collections.Generic.List[object]]::new()

        foreach ($packet in $data.packets) {
            $time = 0.0
            $duration = 0.0
            $size = 0L

            # Prefer presentation timestamps; fall back to DTS
            $validTime = [double]::TryParse(
                [string]$packet.pts_time, $style, $culture, [ref]$time
            )

            if (-not $validTime) {
                $validTime = [double]::TryParse(
                    [string]$packet.dts_time, $style, $culture, [ref]$time
                )
            }

            $validSize = [long]::TryParse(
                [string]$packet.size, [ref]$size
            )

            if (-not $validTime -or -not $validSize -or $size -le 0) {
                continue
            }

            [void][double]::TryParse(
                [string]$packet.duration_time, $style, $culture, [ref]$duration
            )

            $packetList.Add([PSCustomObject]@{
                Time     = $time
                Size     = $size
                Duration = $duration
            })
        }

        if ($packetList.Count -lt 2) {
            Write-Error 'Not enough valid video packets.'
            return
        }

        # Sort by presentation timestamp
        $packets = @($packetList | Sort-Object Time)

        $startTime = [double]$packets[0].Time
        $maxTime = [double]$packets[-1].Time

        [long]$totalBytes = 0
        $maxPacketEnd = $startTime

        foreach ($p in $packets) {
            $totalBytes += [long]$p.Size

            $end = [double]$p.Time + [double]$p.Duration
            if ($end -gt $maxPacketEnd) {
                $maxPacketEnd = $end
            }
        }

        # Determine video duration
        $durationSeconds = 0.0

        if ($maxPacketEnd -gt $maxTime) {
            $durationSeconds = $maxPacketEnd - $startTime
        }
        else {
            foreach ($candidateDuration in @(
                $video.duration,
                $data.format.duration
            )) {
                $parsed = 0.0

                if ([double]::TryParse(
                    [string]$candidateDuration,
                    $style, $culture, [ref]$parsed
                ) -and $parsed -gt 0) {
                    $durationSeconds = $parsed
                    break
                }
            }
        }

        # Last-resort duration estimate using median packet timestamp spacing
        if ($durationSeconds -le 0) {
            $uniqueTimes = @($packets | Select-Object -ExpandProperty Time -Unique)
            $deltas = [System.Collections.Generic.List[double]]::new()

            for ($i = 1; $i -lt $uniqueTimes.Count; $i++) {
                $delta = [double]$uniqueTimes[$i] - [double]$uniqueTimes[$i - 1]
                if ($delta -gt 0) {
                    $deltas.Add($delta)
                }
            }

            if ($deltas.Count -eq 0) {
                Write-Error 'Could not determine video duration.'
                return
            }

            $sortedDeltas = @($deltas | Sort-Object)
            $medianStep = $sortedDeltas[[int][math]::Floor($sortedDeltas.Count / 2)]

            $durationSeconds = ($maxTime - $startTime) + $medianStep
        }

        $averageMbps = ($totalBytes * 8.0) / $durationSeconds / 1e6

        # Rolling-window peak bitrate calculator
        $measurePeak = {
            param(
                [object[]]$Items,
                [double]$Window,
                [double]$FirstTime
            )

            $left = 0
            [long]$sumBytes = 0
            $bestMbps = 0.0
            $bestEnd = $FirstTime

            for ($right = 0; $right -lt $Items.Count; $right++) {
                $sumBytes += [long]$Items[$right].Size

                while (
                    $left -lt $right -and
                    ($Items[$right].Time - $Items[$left].Time) -gt $Window
                ) {
                    $sumBytes -= [long]$Items[$left].Size
                    $left++
                }

                # Only evaluate complete windows
                if (($Items[$right].Time - $FirstTime) -ge $Window) {
                    $rate = ($sumBytes * 8.0) / $Window / 1e6

                    if ($rate -gt $bestMbps) {
                        $bestMbps = $rate
                        $bestEnd = $Items[$right].Time
                    }
                }
            }

            [PSCustomObject]@{
                Mbps = $bestMbps
                At   = [TimeSpan]::FromSeconds(
                    $bestEnd - $FirstTime
                ).ToString('c')
            }
        }

        $peak100 = & $measurePeak $packets 0.1 $startTime
        $peak1s  = & $measurePeak $packets 1.0 $startTime

        # Final report
        [PSCustomObject]@{
            File             = Split-Path -Leaf $file
            Codec            = [string]$video.codec_name
            Resolution       = "$($video.width)x$($video.height)"
            Duration         = [TimeSpan]::FromSeconds($durationSeconds).ToString('c')
            VideoSizeGiB     = [math]::Round($totalBytes / 1GB, 3)
            AverageVideoMbps = [math]::Round($averageMbps, 2)
            Peak100msMbps    = [math]::Round($peak100.Mbps, 2)
            Peak100msAt      = $peak100.At
            Peak1sMbps       = [math]::Round($peak1s.Mbps, 2)
            Peak1sAt         = $peak1s.At
        }
    }
}


. "C:\Users\aksha\OneDrive\Documents\PowerShell\run-profile.ps1"



function SetUP-CPP {
    $BatchFile = 'C:\Users\aksha\Downloads\Portable MSVC\msvc\setup_x64.bat'

    if (!(Test-Path -LiteralPath $BatchFile)) {
        throw "MSVC setup script not found: $BatchFile"
    }

    $command = 'call "{0}" >nul && set' -f $BatchFile
    $output = & $env:ComSpec /d /c $command
    $exitCode = $LASTEXITCODE

    if ($exitCode -ne 0) {
        throw "MSVC environment initialization failed (exit code $exitCode)."
    }

    foreach ($line in $output) {
        if ($line -match '^([^=]+)=(.*)$') {
            [Environment]::SetEnvironmentVariable(
                $Matches[1],
                $Matches[2],
                'Process'
            )
        }
    }

    $compiler = Get-Command cl.exe -ErrorAction SilentlyContinue

    if ($compiler) {
        Write-Host "MSVC activated: $($compiler.Source)" -ForegroundColor Green
    }
    else {
        throw "MSVC environment loaded, but cl.exe was not found."
    }
}
