<#
  NUEVO SID CON SYSPREP (v2, 19/11/2026) para PCs clonados que no pueden compartir carpetas.
  - Conserva el nombre del PC, los usuarios locales, sus archivos y los programas.
  - Se salta la configuracion inicial (sin preguntas, sin pedir internet ni cuenta Microsoft).
  - Se pierden: contrasenas guardadas (navegador, Wi-Fi, credenciales), las apps de la Tienda que
    bloquean Sysprep (se quitan; se pueden reinstalar) y Windows se reactiva solo con internet.
  Ejecutalo en todos los clones MENOS uno (por ejemplo, el que comparte la carpeta).

  Uso:  COMPROBAR.cmd  -> solo revisa y dice si esta LISTO. No cambia nada.
        NUEVO-SID.cmd  -> lo aplica (pide escribir SI).
  Log:  C:\ProgramData\nuevo-sid\nuevo-sid.log

  Fallos de Sysprep que arregla solo:
   1. Apps de la Tienda instaladas para un usuario y no para el sistema (0x80073cf2) -> las quita
      todas, usuario por usuario si hace falta, y comprueba que no queda ninguna ANTES de lanzar.
   2. La Tienda las vuelve a instalar mientras tanto -> bloquea las descargas automaticas de la
      Tienda durante el proceso (se restaura sola al terminar).
   3. Windows actualizado desde otra version (clave Upgrade) -> la quita.
   4. Estado de Sysprep a medias de un intento anterior -> lo resetea.
   5. Archivos de respuesta viejos en C:\Windows\Panther -> los aparta (copia .bak).
   6. Windows Update instalando algo -> espera a que termine y pausa el servicio.
   7. Pantallas de la configuracion inicial (red, cuenta, privacidad) -> saltadas.
  Y NO sigue (sin tocar nada) si: BitLocker/cifrado activo, dominio o Azure AD, reinicio pendiente,
  el idioma de Windows depende solo de una app de la Tienda, o queda alguna app bloqueando.
#>
param([switch]$Comprobar, [switch]$SinPreguntar)

$yo = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $yo.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  $a = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""; if ($Comprobar) { $a += ' -Comprobar' }
  Start-Process powershell.exe -Verb RunAs -ArgumentList $a; exit
}
$dir = 'C:\ProgramData\nuevo-sid'; New-Item -ItemType Directory -Force $dir | Out-Null
$log = "$dir\nuevo-sid.log"
function L($t, $c = 'Gray') { Write-Host "  $t" -ForegroundColor $c; "$(Get-Date -f 'yyyy-MM-dd HH:mm:ss') $t" | Add-Content $log }
function Fin($t) { L "[X] $t" Red; if (-not $SinPreguntar) { Read-Host '  Enter para salir' }; exit 1 }
function SidEquipo { (Get-LocalUser | Select-Object -First 1).SID.AccountDomainSid.Value }
$problemas = New-Object System.Collections.ArrayList   # lo que impide seguir
$arreglos  = New-Object System.Collections.ArrayList   # lo que se arreglara solo

L "=== NUEVO SID v2: $env:COMPUTERNAME $(if($Comprobar){'(SOLO COMPROBAR)'}) ===" Yellow
L "SID que tiene ahora: $(SidEquipo)" Yellow
if (Test-Path "$dir\sid-antes.txt") { L "SID que tenia antes del ultimo Sysprep: $(Get-Content "$dir\sid-antes.txt")" Yellow }

# ================= 1. COMPROBACIONES QUE PARAN (no se arreglan solas) =================
$bl = Get-BitLockerVolume -MountPoint C: -EA SilentlyContinue
if ($bl -and $bl.VolumeStatus -ne 'FullyDecrypted') { [void]$problemas.Add("BitLocker/cifrado de dispositivo activo en C: ($($bl.VolumeStatus)). Ejecuta 'manage-bde -off C:' y espera a que llegue a FullyDecrypted.") }
if ((Get-CimInstance Win32_ComputerSystem).PartOfDomain) { [void]$problemas.Add('El PC esta en un dominio. Hay que sacarlo antes.') }
$dsreg = (dsregcmd /status) -join "`n"
if ($dsreg -match 'AzureAdJoined\s*:\s*YES') { [void]$problemas.Add('El PC esta unido a Azure AD / Entra ID. Sysprep no se puede usar asi.') }
$pend = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
        (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
if ($pend) { [void]$problemas.Add('Windows tiene un reinicio pendiente (actualizaciones). Reinicia el PC y vuelve a ejecutar.') }
if (Get-Process sysprep -EA SilentlyContinue) { [void]$problemas.Add('Sysprep ya esta abierto. Cierralo.') }
if (-not (Test-Path "$PSScriptRoot\verificar.ps1")) { [void]$problemas.Add('Falta verificar.ps1 junto a este script (copia la carpeta entera).') }
$libreGB = [math]::Round((Get-PSDrive C).Free / 1GB, 1)
if ($libreGB -lt 5) { [void]$problemas.Add("Poco espacio libre en C: ($libreGB GB). Deja al menos 5 GB.") }

# ================= 2. APPS DE LA TIENDA QUE BLOQUEAN SYSPREP =================
function Bloqueantes {
  $prov = (Get-AppxProvisionedPackage -Online).PackageName | % { ($_ -split '_')[0] }
  @(Get-AppxPackage -AllUsers | ? { -not $_.IsFramework -and $_.SignatureKind -ne 'System' -and
     ($_.PackageUserInformation | ? InstallState -eq 'Installed') -and ($prov -notcontains $_.Name) })
}
$malas = Bloqueantes
if ($malas.Count) { [void]$arreglos.Add("Quitar apps que bloquean Sysprep: $(($malas.Name | Sort-Object -Unique) -join ', ')") }

# El idioma: solo se puede quitar un paquete de idioma de la Tienda (LXP) si el idioma esta tambien en el sistema
$intl = (dism /online /Get-Intl /English) -join "`n"
foreach ($x in ($malas | ? Name -match 'LanguageExperiencePack')) {
  $tag = $x.Name -replace '^Microsoft\.LanguageExperiencePack',''
  if ($intl -notmatch "Installed language\(s\): $tag") { [void]$problemas.Add("El idioma $tag solo esta como app de la Tienda ($($x.Name)); quitarla cambiaria el idioma de Windows.") }
  else { L "[i] $($x.Name): el idioma $tag esta instalado en el sistema; Windows seguira en $tag." }
}

# ================= 3. LO QUE SE ARREGLA SOLO =================
$rm = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\ReserveManager' -EA SilentlyContinue
$rsEstado = ((dism /online /Get-ReservedStorageState /English) -join ' ')
if ($rsEstado -match 'Enabled' -or ($rm -and $rm.ActiveScenario)) { [void]$arreglos.Add("Desactivar el almacenamiento reservado de Windows Update (si no, Sysprep falla con 0x800F0975). ActiveScenario=$($rm.ActiveScenario)") }
if (Test-Path 'HKLM:\SYSTEM\Setup\Upgrade') { [void]$arreglos.Add('Quitar la marca de Windows actualizado desde otra version (HKLM\SYSTEM\Setup\Upgrade)') }
$st = Get-ItemProperty 'HKLM:\SYSTEM\Setup\Status\SysprepStatus' -EA SilentlyContinue
if ($st -and ($st.GeneralizationState -ne 7 -or ($st.CleanupState -and $st.CleanupState -ne 2))) { [void]$arreglos.Add("Resetear estado de Sysprep a medias (GeneralizationState=$($st.GeneralizationState))") }
$viejos = @('C:\Windows\Panther\unattend.xml','C:\Windows\Panther\Unattend\unattend.xml','C:\Windows\Panther\autounattend.xml') | ? { Test-Path $_ }
if ($viejos) { [void]$arreglos.Add("Apartar archivos de respuesta viejos: $($viejos -join ', ')") }
if (Get-Process TiWorker -EA SilentlyContinue) { [void]$arreglos.Add('Windows Update esta instalando algo: se esperara a que termine') }

# ================= RESUMEN =================
$usuarios = Get-LocalUser | ? Enabled
L "[i] Usuarios que se conservan: $(($usuarios.Name) -join ', ')"
L "[i] Idioma: $((Get-UICulture).Name)  Zona horaria: $((Get-TimeZone).Id)  Libre en C: $libreGB GB"
foreach ($a in $arreglos) { L "[*] Se arreglara solo: $a" Cyan }
if ($problemas.Count) { foreach ($p in $problemas) { L "[X] $p" Red }; Fin 'NO esta listo. Corrige lo de arriba (en rojo) y vuelve a ejecutar. No se ha cambiado nada.' }
if ($Comprobar) { L '[OK] LISTO para Sysprep. Ejecuta NUEVO-SID.cmd para aplicarlo. (No se ha cambiado nada.)' Green; if (-not $SinPreguntar) { Read-Host '  Enter' }; exit 0 }

if (-not $SinPreguntar) {
  Write-Host "`n  El PC se reiniciara y en unos 10-15 min volvera con SID nuevo, mismo nombre y usuarios." -ForegroundColor Cyan
  Write-Host "  Se pierden las contrasenas guardadas. NO apagues el PC mientras tanto." -ForegroundColor Cyan
  if ((Read-Host "`n  Escribe SI para continuar") -ne 'SI') { exit }
}

# ================= 4. APLICAR ARREGLOS =================
# 4a. Que la Tienda no reinstale nada durante el proceso (se restaura en SetupComplete.cmd)
$pol = 'HKLM:\SOFTWARE\Policies\Microsoft\WindowsStore'
$antesAuto = (Get-ItemProperty $pol -Name AutoDownload -EA SilentlyContinue).AutoDownload
# Si un intento anterior se corto con la Tienda ya pausada (2), conservar el valor ORIGINAL guardado entonces
if ("$antesAuto" -eq '2' -and (Test-Path "$dir\store-autodownload-antes.txt") -and (Test-Path "$dir\store-pausada-por-script.txt")) { $antesAuto = (Get-Content "$dir\store-autodownload-antes.txt" | Select-Object -First 1) }
else { "$antesAuto" | Set-Content "$dir\store-autodownload-antes.txt" }
'ok' | Set-Content "$dir\store-pausada-por-script.txt"
# Foto de como estaba el PC, para que la verificacion de despues compare con esto
@{ sshd = [bool](Get-Service sshd -EA SilentlyContinue); tarea_z = [bool](Get-ScheduledTask CarpetaSSHFS-Conectar -EA SilentlyContinue)
   z = [bool](Test-Path 'Z:\' -EA SilentlyContinue); red = [bool](Get-NetIPAddress -AddressFamily IPv4 -EA SilentlyContinue | ? { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254*' })
   activado = ((Get-CimInstance SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" -EA SilentlyContinue | Select-Object -First 1).LicenseStatus -eq 1)
} | ConvertTo-Json | Set-Content "$dir\estado-antes.json"
New-Item $pol -Force | Out-Null; Set-ItemProperty $pol AutoDownload 2 -Type DWord
Get-Process WinStore.App, InstallService -EA SilentlyContinue | Stop-Process -Force -EA SilentlyContinue
L '[*] Descargas automaticas de la Tienda pausadas durante el proceso'

# 4b. Esperar a Windows Update y pausarlo
if (Get-Process TiWorker -EA SilentlyContinue) {
  L '[*] Windows Update esta instalando algo (funciona sin red). Lo mas seguro es esperar a que termine.' Yellow
  if (-not $SinPreguntar) { Write-Host '      Recomendado: ESPERAR. Pulsa C solo si tienes prisa (si Update esta a medias Sysprep puede fallar).' -ForegroundColor Yellow }
  $fin = (Get-Date).AddMinutes(10)
  while ((Get-Process TiWorker -EA SilentlyContinue) -and (Get-Date) -lt $fin) {
    $quedan = [int]($fin - (Get-Date)).TotalSeconds
    Write-Host ("`r      Esperando a Windows Update... {0:00}:{1:00} restantes   " -f [math]::Floor($quedan/60), ($quedan % 60)) -NoNewline -ForegroundColor Yellow
    if (-not $SinPreguntar -and [Console]::KeyAvailable) { $k = [Console]::ReadKey($true); if ($k.Key -eq 'C') { Write-Host ''; L '[*] Elegido continuar sin esperar a Windows Update.' Yellow; break } }
    Start-Sleep -Milliseconds 500
  }
  Write-Host ''
  if (-not (Get-Process TiWorker -EA SilentlyContinue)) { L '[OK] Windows Update ha terminado.' Green } else { L '[*] Se continua aunque Windows Update siga (se pausa ahora).' Yellow }
}
Stop-Service wuauserv, UsoSvc -Force -EA SilentlyContinue
if ((Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')) { Fin 'Windows Update ha dejado un reinicio pendiente. Reinicia y vuelve a ejecutar.' }
# 4b2. Almacenamiento reservado (Sysprep falla con 0x800F0975 "reserved storage is in use")
$rmk = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\ReserveManager'
$r = (dism /online /Set-ReservedStorageState /State:Disabled /English) -join ' '
if ($r -match 'successfully|correctamente') { L '[*] Almacenamiento reservado desactivado' }
else {
  # En uso por una actualizacion a medias: se marca como libre (metodo conocido para Sysprep)
  $prev = Get-ItemProperty $rmk -EA SilentlyContinue
  "ActiveScenario=$($prev.ActiveScenario) ShippedWithReserves=$($prev.ShippedWithReserves)" | Set-Content "$dir\reservemanager-antes.txt"
  Set-ItemProperty $rmk ActiveScenario 0 -Type DWord -EA SilentlyContinue
  Set-ItemProperty $rmk ShippedWithReserves 0 -Type DWord -EA SilentlyContinue
  $r2 = (dism /online /Set-ReservedStorageState /State:Disabled /English) -join ' '
  L "[*] Almacenamiento reservado marcado como libre ($(if($r2 -match 'successfully'){'y desactivado'}else{'DISM: ' + ($r2 -replace '\s+',' ').Substring(0,[Math]::Min(120,$r2.Length))}))" Yellow
}
$chk = Get-ItemProperty $rmk -EA SilentlyContinue
if ($chk.ActiveScenario) { Fin "El almacenamiento reservado sigue en uso (ActiveScenario=$($chk.ActiveScenario)). Reinicia el PC, espera 5 min a que Windows Update termine y vuelve a ejecutar. No se ha cambiado nada importante." }

# 4c. Registro de Sysprep
if (Test-Path 'HKLM:\SYSTEM\Setup\Upgrade') { Remove-Item 'HKLM:\SYSTEM\Setup\Upgrade' -Recurse -Force; L '[*] Quitada la marca Upgrade' }
Set-ItemProperty 'HKLM:\SYSTEM\Setup\Status\SysprepStatus' GeneralizationState 7 -Type DWord -EA SilentlyContinue
Set-ItemProperty 'HKLM:\SYSTEM\Setup\Status\SysprepStatus' CleanupState 2 -Type DWord -EA SilentlyContinue
foreach ($v in $viejos) { Move-Item $v "$v.bak-$(Get-Date -f yyyyMMddHHmm)" -Force; L "[*] Apartado $v" }

# 4d. Quitar apps bloqueantes (hasta 3 pasadas, por si la Tienda reinstala alguna)
for ($pasada = 1; $pasada -le 3; $pasada++) {
  $malas = Bloqueantes
  if (-not $malas.Count) { break }
  L "[*] Pasada $pasada quitando: $(($malas.Name | Sort-Object -Unique) -join ', ')"
  foreach ($p in $malas) {
    $ok = $false
    try { Remove-AppxPackage -Package $p.PackageFullName -AllUsers -EA Stop; $ok = $true } catch { $e1 = $_.Exception.Message }
    if (-not $ok) {
      foreach ($u in ($p.PackageUserInformation | ? InstallState -eq 'Installed')) {
        try { Remove-AppxPackage -Package $p.PackageFullName -User $u.UserSecurityId.Sid -EA Stop; $ok = $true }
        catch { L "    $($p.Name) (usuario $($u.UserSecurityId.Username)): $($_.Exception.Message)" Yellow } }
    }
    L "    $(if($ok){'quitada'}else{"NO se pudo quitar ($e1)"}) $($p.Name)" $(if($ok){'Gray'}else{'Yellow'})
  }
  Start-Sleep 5
}
$quedan = Bloqueantes
if ($quedan.Count) { Fin "Siguen bloqueando Sysprep: $(($quedan.Name | Sort-Object -Unique) -join ', '). NO lanzo Sysprep (las apps quitadas no afectan). Avisa con este log." }
L '[OK] Ninguna app bloquea Sysprep.' Green

# 4e. Saltar la pantalla de "necesitas internet" de Windows 11
Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\OOBE' BypassNRO 1 -Type DWord -EA SilentlyContinue

# ================= 5. ARCHIVO DE RESPUESTAS =================
$nombre = $env:COMPUTERNAME
$tz = (Get-TimeZone).Id
$teclado = (Get-WinUserLanguageList)[0].InputMethodTips[0]
$xml = @"
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
  <settings pass="generalize">
    <component name="Microsoft-Windows-Security-SPP" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <SkipRearm>1</SkipRearm>
    </component>
    <component name="Microsoft-Windows-PnpSysprep" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <PersistAllDeviceInstalls>true</PersistAllDeviceInstalls>
    </component>
  </settings>
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <ComputerName>$nombre</ComputerName>
      <TimeZone>$tz</TimeZone>
    </component>
    <component name="Microsoft-Windows-Deployment" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <RunSynchronous>
        <RunSynchronousCommand wcm:action="add">
          <Order>1</Order>
          <Path>reg add HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\OOBE /v BypassNRO /t REG_DWORD /d 1 /f</Path>
        </RunSynchronousCommand>
      </RunSynchronous>
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <InputLocale>$teclado</InputLocale>
      <SystemLocale>$((Get-WinSystemLocale).Name)</SystemLocale>
      <UILanguage>$((Get-UICulture).Name)</UILanguage>
      <UserLocale>$((Get-Culture).Name)</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <OOBE>
        <HideEULAPage>true</HideEULAPage>
        <HideOEMRegistrationScreen>true</HideOEMRegistrationScreen>
        <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
        <HideLocalAccountScreen>true</HideLocalAccountScreen>
        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
        <NetworkLocation>Work</NetworkLocation>
        <ProtectYourPC>3</ProtectYourPC>
        <SkipMachineOOBE>true</SkipMachineOOBE>
        <SkipUserOOBE>true</SkipUserOOBE>
      </OOBE>
      <TimeZone>$tz</TimeZone>
    </component>
  </settings>
</unattend>
"@
$xml | Set-Content -Encoding UTF8 "$dir\unattend.xml"
try { [xml](Get-Content "$dir\unattend.xml" -Raw) | Out-Null } catch { Fin "El archivo de respuestas no es valido: $($_.Exception.Message)" }

# ================= 6. AL VOLVER: restaurar Tienda y Windows Update, y aviso del SID =================
# SetupComplete.cmd lo ejecuta Windows como SYSTEM al terminar la configuracion (antes del inicio de sesion)
$sc = 'C:\Windows\Setup\Scripts'; New-Item -ItemType Directory -Force $sc | Out-Null
if (Test-Path "$sc\SetupComplete.cmd") { Copy-Item "$sc\SetupComplete.cmd" "$dir\SetupComplete.cmd.antes" -Force }
$restAuto = 'del /q C:\ProgramData\nuevo-sid\store-pausada-por-script.txt' + "`r`n" + $(if ("$antesAuto") { "reg add HKLM\SOFTWARE\Policies\Microsoft\WindowsStore /v AutoDownload /t REG_DWORD /d $antesAuto /f" } else { 'reg delete HKLM\SOFTWARE\Policies\Microsoft\WindowsStore /v AutoDownload /f' })
@"
@echo off
echo %date% %time% SetupComplete nuevo-sid >> C:\ProgramData\nuevo-sid\nuevo-sid.log
$restAuto
sc config wuauserv start= demand
net start wuauserv
net start UsoSvc
"@ + $(if (Test-Path "$dir\SetupComplete.cmd.antes") { "`r`ncall `"$dir\SetupComplete.cmd.antes`"" } else { '' }) | Set-Content -Encoding ASCII "$sc\SetupComplete.cmd"

# Respaldo por si Windows no ejecuta SetupComplete.cmd (pasa con licencias OEM): tarea SYSTEM al arrancar
"$restAuto`r`nsc config wuauserv start= demand`r`nnet start wuauserv`r`nnet start UsoSvc`r`nschtasks /delete /tn NuevoSid-Restaurar /f" | Set-Content -Encoding ASCII "$dir\restaurar.cmd"
Register-ScheduledTask NuevoSid-Restaurar -Action (New-ScheduledTaskAction -Execute 'cmd.exe' -Argument "/c `"$dir\restaurar.cmd`"") -Trigger (New-ScheduledTaskTrigger -AtStartup) -Principal (New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -RunLevel Highest) -Force | Out-Null

$antes = SidEquipo
$antes | Set-Content "$dir\sid-antes.txt"
$env:COMPUTERNAME | Set-Content "$dir\nombre-antes.txt"
Copy-Item "$PSScriptRoot\verificar.ps1" "$dir\verificar.ps1" -Force
@'
$marca = "$env:LOCALAPPDATA\nuevo-sid-visto.txt"; if (Test-Path $marca) { exit }; 'ok' | Set-Content $marca
Start-Sleep 60   # dar tiempo a que arranquen la red y la unidad Z:
& 'C:\ProgramData\nuevo-sid\verificar.ps1'
Unregister-ScheduledTask NuevoSid-Aviso -Confirm:$false -EA SilentlyContinue
'@ | Set-Content -Encoding UTF8 "$dir\aviso.ps1"
$acc = New-ScheduledTaskAction -Execute powershell.exe -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File $dir\aviso.ps1"
Register-ScheduledTask NuevoSid-Aviso -Action $acc -Trigger (New-ScheduledTaskTrigger -AtLogOn) -Principal (New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Highest) -Force | Out-Null
L "[*] SID ANTES:  $antes" Yellow
L '[*] Al volver, 1 min despues de iniciar sesion, saldra la verificacion completa (verde/rojo). A mano: VERIFICAR.cmd' Yellow

# ================= 7. SYSPREP =================
L '[*] Lanzando Sysprep (generalize). El PC se reiniciara solo...' Cyan
$pl = "$env:WINDIR\System32\Sysprep\Panther"
Remove-Item "$pl\setuperr.log" -EA SilentlyContinue
$p = Start-Process "$env:WINDIR\System32\Sysprep\sysprep.exe" -ArgumentList "/generalize /oobe /reboot /quiet /unattend:$dir\unattend.xml" -PassThru
$p.WaitForExit()
Start-Sleep 5
$err = Get-Content "$pl\setuperr.log" -EA SilentlyContinue
if ($err) {
  Copy-Item "$pl\setupact.log" "$dir\setupact-fallo.log" -Force -EA SilentlyContinue
  L '[X] Sysprep ha fallado (el PC NO se ha cambiado):' Red; $err | Select-Object -Last 15 | % { L "    $_" Red }
  $apps = $err | Select-String 'Package (\S+) was installed for a user' | % { $_.Matches[0].Groups[1].Value } | Sort-Object -Unique
  if ($apps) { L "[*] Bloquea la app: $($apps -join ', '). Vuelve a ejecutar NUEVO-SID (la quitara)." Yellow }
  # deshacer lo temporal para dejar el PC como estaba
  & cmd /c "$sc\SetupComplete.cmd" | Out-Null
  if (Test-Path "$dir\SetupComplete.cmd.antes") { Copy-Item "$dir\SetupComplete.cmd.antes" "$sc\SetupComplete.cmd" -Force } else { Remove-Item "$sc\SetupComplete.cmd" -Force -EA SilentlyContinue }
  Unregister-ScheduledTask NuevoSid-Aviso,NuevoSid-Restaurar -Confirm:$false -EA SilentlyContinue
  Fin "Copia del log en $dir\setupact-fallo.log" }
L '[OK] Sysprep en marcha, reiniciando. Vuelve en 10-15 min. NO apagues el PC.' Green
