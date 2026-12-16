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
foreach($item in 'KiwyRemote.exe','KiwyHost.exe','Web/equipos.html','LICENSE','THIRD_PARTY_LICENSES.md'){
    if(!(Test-Path -LiteralPath "$Payload/$item")){throw "Falta $item"}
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
Invoke-Wizard "$folder/unins000.exe"
if((Test-Path $key) -or (Test-Path "$folder/KiwyRemote.exe") -or (Test-Path "$folder/KiwyHost.exe")){
    throw 'Quedaron componentes instalados'
}
Write-Host 'Installer, launch and uninstall checks passed'
