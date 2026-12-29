param(
    [string]$ModelPath
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$project = Join-Path $root 'App/PromptMythmaker.App.csproj'
$version = ([xml](Get-Content -LiteralPath $project -Raw)).Project.PropertyGroup.Version
$modelName = 'ggml-base-q5_1.bin'
$modelHash = '422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898'
$modelUrl = 'https://huggingface.co/ggerganov/whisper.cpp/resolve/c521a4b02f422512d734391fdf08bb08c0862f68/ggml-base-q5_1.bin'
$modelMirror = $modelUrl -replace '^https://huggingface\.co/', 'https://hf-mirror.com/'
$artifactName = "PromptMythmaker-${version}-win-x64.zip"
$temp = Join-Path ([System.IO.Path]::GetTempPath()) ('prompt-mythmaker-build-' + [Guid]::NewGuid().ToString('N'))
$publish = Join-Path $temp 'publish'
$dist = Join-Path $root 'dist'

try {
    New-Item -ItemType Directory -Path $temp | Out-Null
    if (-not $ModelPath) {
        $ModelPath = Join-Path (Join-Path $root 'models') $modelName
        if (-not (Test-Path -LiteralPath $ModelPath -PathType Leaf)) {
            $download = Join-Path $temp $modelName
            try {
                Invoke-WebRequest -Uri $modelUrl -UseBasicParsing -TimeoutSec 60 -OutFile $download
            }
            catch {
                Invoke-WebRequest -Uri $modelMirror -UseBasicParsing -TimeoutSec 120 -OutFile $download
            }
            $ModelPath = $download
        }
    }
    if ((Get-FileHash -LiteralPath $ModelPath -Algorithm SHA256).Hash -ne $modelHash) {
        throw 'Offline speech model SHA-256 mismatch.'
    }

    & dotnet run --project (Join-Path $root 'Tests/PromptMythmaker.Tests.csproj') -c Release
    if ($LASTEXITCODE -ne 0) { throw 'Mac parity or Codex validation failed.' }

    # A cached project-reference DLL can retain an absolute path to its old debug symbols.
    $releaseArgs = @('-c', 'Release', '-r', 'win-x64', '--self-contained', 'true',
        '-p:DebugType=None', '-p:DebugSymbols=false', "-p:PathMap=$root=/_/windows")
    & dotnet build $project @releaseArgs --no-incremental
    if ($LASTEXITCODE -ne 0) { throw 'Windows rebuild failed.' }
    & dotnet publish $project @releaseArgs --no-restore -o $publish
    if ($LASTEXITCODE -ne 0) { throw 'Windows publish failed.' }
    if (-not (Test-Path -LiteralPath (Join-Path $publish 'PixelPotato.exe') -PathType Leaf)) {
        throw 'Expected Windows executable is missing.'
    }
    $speechRuntime = Join-Path $publish 'runtimes/noavx/win-x64'
    foreach ($library in @('whisper.dll', 'ggml-whisper.dll', 'ggml-base-whisper.dll', 'ggml-cpu-whisper.dll')) {
        if (-not (Test-Path -LiteralPath (Join-Path $speechRuntime $library) -PathType Leaf)) {
            throw "Native x64 speech runtime is missing $library."
        }
    }
    $modelDir = Join-Path $publish 'models'
    New-Item -ItemType Directory -Path $modelDir -Force | Out-Null
    Copy-Item -LiteralPath $ModelPath -Destination (Join-Path $modelDir $modelName)
    Copy-Item -LiteralPath (Join-Path $root 'README.md'), (Join-Path $root 'THIRD-PARTY-NOTICES.txt') -Destination $publish
    $licenses = Join-Path $publish 'licenses'
    New-Item -ItemType Directory -Path $licenses -Force | Out-Null
    $assets = Get-Content -LiteralPath (Join-Path $root 'App/obj/project.assets.json') -Raw | ConvertFrom-Json
    $runtime = Get-Content -LiteralPath (Join-Path $publish 'PixelPotato.runtimeconfig.json') -Raw | ConvertFrom-Json
    foreach ($framework in $runtime.runtimeOptions.includedFrameworks) {
        $packageId = $framework.name.ToLowerInvariant() + '.runtime.win-x64'
        $package = $null
        foreach ($cache in $assets.packageFolders.PSObject.Properties.Name) {
            $candidate = Join-Path (Join-Path $cache $packageId) $framework.version
            if (Test-Path -LiteralPath $candidate -PathType Container) {
                $package = $candidate
                break
            }
        }
        if (-not $package) { throw "Runtime package not found for $($framework.name)." }
        Get-ChildItem -LiteralPath $package -File | Where-Object { $_.Name -match '^(LICENSE|THIRD-PARTY-NOTICES)(\.TXT)?$' } | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $licenses ($framework.name + '-' + $_.Name))
        }
    }
    $archive = Join-Path $temp $artifactName
    Compress-Archive -Path (Join-Path $publish '*') -DestinationPath $archive -CompressionLevel Optimal
    New-Item -ItemType Directory -Path $dist -Force | Out-Null
    Copy-Item -LiteralPath $archive -Destination (Join-Path $dist $artifactName) -Force
    Get-FileHash -LiteralPath (Join-Path $dist $artifactName) -Algorithm SHA256
}
finally {
    if (Test-Path -LiteralPath $temp -PathType Container) {
        Remove-Item -LiteralPath $temp -Recurse -Force
    }
}
