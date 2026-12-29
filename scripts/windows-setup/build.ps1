[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Payload,
    [Parameter(Mandatory)][string]$Output,
    [Parameter(Mandatory)][string]$Compiler,
    [switch]$TestOnCleanRunner
)
$ErrorActionPreference='Stop'
$Payload=(Resolve-Path $Payload).Path
$Output=(New-Item -ItemType Directory -Force $Output).FullName
foreach($item in 'KiwyRemote.exe','KiwyRemote.dll','KiwyHost.exe','Web/equipos.html','Web/equipos.js','WebView2Loader.dll','ZXing.Net-LICENSE.txt','LICENSE','THIRD_PARTY_LICENSES.md'){
    if(!(Test-Path -LiteralPath "$Payload/$item")){throw "Falta $item"}
}
$assembly=[Reflection.AssemblyName]::GetAssemblyName((Join-Path $Payload 'KiwyRemote.dll'))
$version=$assembly.Version.ToString(3)
if(!(Select-String -LiteralPath "$PSScriptRoot/KiwyRemote.iss" -Pattern "^AppVersion=$([regex]::Escape($version))$" -Quiet)){
    throw 'La versión del instalador no coincide con Kiwy Remote'
}
& $Compiler '/Qp' "/DPayload=$Payload" "/O$Output" "$PSScriptRoot/KiwyRemote.iss"
if($LASTEXITCODE -ne 0){throw 'No se pudo compilar el instalador'}
$installer=Join-Path $Output 'KiwyRemote-Setup-x64.exe'
if(!$TestOnCleanRunner){return}
if($env:GITHUB_ACTIONS -ne 'true' -or $env:KIWY_RUNNER -ne 'github-hosted'){throw 'Esta prueba solo se ejecuta en un runner desechable de GitHub'}
$folder=Join-Path $env:LOCALAPPDATA 'Programs/Kiwy Remote'
$key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\KiwyRemote.Windows_is1'
if((Test-Path $folder) -or (Test-Path $key)){throw 'Se esperaba un perfil sin Kiwy Remote'}
function Invoke-Wizard($File) {
    $process=Start-Process -FilePath $File -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/SP-' -Wait -PassThru
    if($process.ExitCode -ne 0){throw "Error del asistente $($process.ExitCode)"}
}
Invoke-Wizard $installer
if(!(Test-Path $key)){throw 'Falta el registro de desinstalación'}
if((Get-ItemPropertyValue -LiteralPath $key -Name DisplayVersion) -ne $version){throw 'Versión instalada incorrecta'}
foreach($file in Get-ChildItem $Payload -File -Recurse){
    $relative=[IO.Path]::GetRelativePath($Payload,$file.FullName)
    if((Get-FileHash -LiteralPath $file.FullName).Hash -ne (Get-FileHash -LiteralPath (Join-Path $folder $relative)).Hash){
        throw "Cambió $relative"
    }
}
Write-Host 'Installed files match the portable build'
$app=Start-Process -FilePath "$folder/KiwyRemote.exe" -WorkingDirectory $folder -PassThru
try {
    Start-Sleep -Seconds 5
    $app.Refresh()
    if($app.HasExited -or $app.MainWindowHandle -eq 0){throw 'No abrió la ventana instalada'}
} finally {
    if(!$app.HasExited){$null=$app.CloseMainWindow();if(!$app.WaitForExit(5000)){$app.Kill()}}
}
$runKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if(!(Test-Path $runKey)){ New-Item $runKey -Force | Out-Null }
if(Get-ItemProperty -LiteralPath $runKey -Name 'Kiwy Remote' -ErrorAction SilentlyContinue){throw 'Unexpected startup activation'}
$profileDir=Join-Path $env:LOCALAPPDATA 'KiwyRemote'
New-Item -ItemType Directory -Force $profileDir | Out-Null
Set-Content "$profileDir/devices.dat" 'installer fixture'
Set-Content "$profileDir/session-test.bin" 'installer fixture'
Set-Content "$profileDir/equipment.txt" 'preserve'
Invoke-Wizard "$folder/unins000.exe"
if((Test-Path "$profileDir/devices.dat") -or (Test-Path "$profileDir/session-test.bin") -or !(Test-Path "$profileDir/equipment.txt")){throw 'Profile cleanup failed'}
if((Test-Path $key) -or (Test-Path "$folder/KiwyRemote.exe") -or (Test-Path "$folder/KiwyHost.exe")){
    throw 'Quedaron componentes instalados'
}
Write-Host 'Installer, launch and uninstall checks passed'
