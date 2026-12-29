[CmdletBinding()]
param([string]$Cache=(Join-Path $env:LOCALAPPDATA 'KiwyRemoteBuild'))
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$build=Join-Path $Cache 'native'
$out=Join-Path $root 'dist/KiwyRemote-Windows-x64'
if(Test-Path $out){throw 'Mueve la compilación anterior de dist/KiwyRemote-Windows-x64 antes de continuar.'}
function Invoke-Checked {
    $command = $args[0]
    $nativeArgs = @($args | Select-Object -Skip 1)
    & $command @nativeArgs
    if($LASTEXITCODE -ne 0){ throw "Falló $Command" }
}
& "$root/tailrtc/scripts/build_mbedtls_min.ps1" -Architecture x64
Invoke-Checked cmake -S $PSScriptRoot -B $build -A x64 '-DTAILREMOTE_VERSION=0.8.3'
Invoke-Checked cmake --build $build --config Release --target KiwyHost kiwy-pair-test kiwy-inbox-test kiwy-exchange-test --parallel 3
Invoke-Checked "$build/Release/kiwy-pair-test.exe"
Invoke-Checked "$build/Release/kiwy-inbox-test.exe"
Invoke-Checked "$build/Release/kiwy-exchange-test.exe"
Invoke-Checked dotnet run --project "$PSScriptRoot/Checks" --configuration Release
Invoke-Checked dotnet restore "$PSScriptRoot/KiwyRemote" --locked-mode -r win-x64
Invoke-Checked dotnet publish "$PSScriptRoot/KiwyRemote" --configuration Release -r win-x64 --no-restore --self-contained true -o $out
Copy-Item "$build/Release/KiwyHost.exe" $out
Copy-Item "$root/LICENSE","$root/THIRD_PARTY_LICENSES.md","$PSScriptRoot/README.md" $out
$packages=(dotnet nuget locals global-packages --list) -replace '^.*?:\s+', ''
$webviewLicense=Join-Path $packages 'microsoft.web.webview2/1.0.3650.58/LICENSE.txt'
Copy-Item $webviewLicense "$out/WebView2-LICENSE.txt"
New-Item -ItemType Directory "$out/Web" | Out-Null
Get-ChildItem "$root/web" -File | Where-Object Extension -in '.css','.js','.html','.svg','.png','.webmanifest' | Copy-Item -Destination "$out/Web"
foreach($file in 'Web/index.html','Web/equipos.html','Web/app.js','KiwyHost.exe','KiwyRemote.exe','WebView2Loader.dll'){
    if(!(Test-Path "$out/$file")){throw "Falta $file"}
}
$check=Start-Process "$out/KiwyRemote.exe" -PassThru
try {
    Start-Sleep -Seconds 5
    $check.Refresh()
    if($check.HasExited -or $check.MainWindowHandle -eq 0){throw 'No se abrió la ventana del visor'}
} finally {
    if(!$check.HasExited){$null=$check.CloseMainWindow();if(!$check.WaitForExit(5000)){$check.Kill()}}
}
