# Build from a previously configured Flutter Windows checkout. This lane never
# downloads a speech model, opts into recognition, or opens an input device.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$BuildDirectory,
      [Parameter(Mandatory)][string]$SdkDirectory,
      [Parameter(Mandatory)][string]$PortAudioDirectory)
$ErrorActionPreference = 'Stop'
function Find-Unique([string]$Root, [string]$Name) {
    $files = @(Get-ChildItem -LiteralPath $Root -Recurse -File -Filter $Name)
    if ($files.Count -ne 1) { throw "Expected one $Name under $Root" }
    return $files[0]
}
$header = Find-Unique $SdkDirectory 'c-api.h'
$sherpa = Find-Unique $SdkDirectory 'sherpa-onnx-c-api.lib'
$port = @(Get-ChildItem -LiteralPath (Join-Path $PortAudioDirectory 'lib') -File -Filter '*portaudio*.lib' |
    Where-Object { $_.Name -notmatch 'cpp' })
if ($port.Count -ne 1) { throw 'Expected one release PortAudio C library' }
$root = Split-Path $PSScriptRoot -Parent
cmake -S (Join-Path $root 'windows') -B $BuildDirectory -DNEURA_ENABLE_WINDOWS_ON_DEVICE_ASR=ON `
    "-DNEURA_SHERPA_ONNX_INCLUDE_DIR=$($header.Directory.Parent.Parent.FullName)" `
    "-DNEURA_SHERPA_ONNX_LIBRARY=$($sherpa.FullName)" `
    "-DNEURA_PORTAUDIO_INCLUDE_DIR=$(Join-Path $PortAudioDirectory 'include')" `
    "-DNEURA_PORTAUDIO_LIBRARY=$($port[0].FullName)"
if ($LASTEXITCODE) { throw 'Enabled speech configuration failed' }
cmake --build $BuildDirectory --config Release
if ($LASTEXITCODE) { throw 'Enabled speech build failed' }
$out = Join-Path $BuildDirectory 'runner/Release'
$dlls = @('sherpa-onnx-c-api.dll','onnxruntime.dll','onnxruntime_providers_shared.dll') |
    ForEach-Object { Get-Item -LiteralPath (Join-Path $sherpa.DirectoryName $_) }
$dlls += @(Get-ChildItem (Join-Path $PortAudioDirectory 'bin') -File -Filter '*portaudio*.dll')
foreach ($dll in $dlls) { Copy-Item $dll.FullName $out -Force }
$dumpbin = Get-ChildItem "${env:ProgramFiles}\Microsoft Visual Studio" -Recurse -File -Filter dumpbin.exe |
    Where-Object { $_.FullName -match 'Hostx64\\x64' } | Select-Object -First 1
$binary = Find-Unique $out 'neuro_companion.exe'
if (-not $dumpbin) { throw 'Missing MSVC import inspector' }
$imports = & $dumpbin.FullName /dependents $binary.FullName
if ($LASTEXITCODE -or ($imports -join ' ') -notmatch 'sherpa-onnx-c-api\.dll') {
    throw 'Enabled runner has no Sherpa import'
}
Get-FileHash $binary.FullName -Algorithm SHA256
# Import both libraries and call version queries without enumerating audio devices.
@'
import ctypes
import os
import pathlib
import sys
root = pathlib.Path(sys.argv[1]).resolve()
with os.add_dll_directory(str(root)):
    sherpa = ctypes.WinDLL(str(root / 'sherpa-onnx-c-api.dll'))
    sherpa.SherpaOnnxGetVersionStr.restype = ctypes.c_char_p
    version = sherpa.SherpaOnnxGetVersionStr()
    if not version or b'1.12.14' not in version:
        raise SystemExit('Unexpected Sherpa runtime version')
    ports = [p for p in root.glob('*portaudio*.dll') if 'cpp' not in p.name.lower()]
    if len(ports) != 1 or ctypes.WinDLL(str(ports[0])).Pa_GetVersion() <= 0:
        raise SystemExit('PortAudio runtime is unavailable')
'@ | python - $out
if ($LASTEXITCODE) { throw 'Enabled runtime load check failed' }
