<#
  CAMBIAR EL SID DE UN PC CLONADO (para que comparta carpetas con normalidad)
  Usa SIDCHG (Stratesave): pone un SID nuevo aleatorio sin reinstalar ni borrar usuarios/programas.
  Necesita una clave: la de prueba del mes (https://www.stratesave.com/html/sidchg.html, apartado
  "Trial key") para evaluar, o una licencia comprada para uso real.

  Ejecutalo en los PCs clonados MENOS en uno (basta con que todos tengan SID distinto).
  El PC se reinicia y tarda unos minutos: NO lo apagues ni inicies sesion hasta que termine.
#>
param([string]$Clave = '', [switch]$SoloVer)

$yo = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $yo.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  $a = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""; if ($SoloVer) { $a += ' -SoloVer' }
  Start-Process powershell.exe -Verb RunAs -ArgumentList $a; exit
}
$aqui = Split-Path -Parent $PSCommandPath
$exe  = Get-ChildItem $aqui -Filter 'sidchg64*.exe' -EA SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
function SidEquipo { $s = (New-Object Security.Principal.NTAccount("$env:COMPUTERNAME\$env:USERNAME")).Translate([Security.Principal.SecurityIdentifier]).Value; $s -replace '-\d+$','' }
function Mal($t) { Write-Host "`n  [X] $t" -ForegroundColor Red; Read-Host '  Pulsa Enter para salir'; exit 1 }

Clear-Host
Write-Host "`n  CAMBIAR SID DE ESTE PC ($env:COMPUTERNAME)`n" -ForegroundColor Yellow
Write-Host "  SID actual del equipo: $(SidEquipo)"
if ($SoloVer) { Write-Host "`n  Compara este numero en cada PC: si dos coinciden, son clones."; Read-Host "`n  Enter para salir"; exit }

# --- Comprobaciones de seguridad ---
if (-not $exe) { Mal "Falta sidchg64*.exe junto a este script. Descargalo de https://www.stratesave.com/html/sidchg.html" }
$bl = Get-BitLockerVolume -MountPoint C: -EA SilentlyContinue
if ($bl -and $bl.ProtectionStatus -eq 'On') { Mal "BitLocker esta ACTIVADO en C:. Con BitLocker se pueden perder todos los datos. Desactivalo primero." }
$pend = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
        (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
if ($pend) { Mal "Windows tiene un reinicio pendiente (actualizaciones). Reinicia el PC y vuelve a ejecutar esto." }
if ((Get-CimInstance Win32_ComputerSystem).PartOfDomain) { Mal "Este PC esta en un dominio: habria que sacarlo y volver a unirlo. No lo hago automatico." }

Write-Host @"

  Esto va a:
   1. Crear un punto de restauracion.
   2. Cambiar el SID por uno nuevo aleatorio (usuarios, archivos y programas se conservan).
   3. REINICIAR el PC. Tras reiniciar sale un mensaje de progreso: NO apagues ni toques
      el PC hasta que termine (unos minutos).
  Puede perderse alguna configuracion de Edge (pagina de inicio, buscador).
  Haz copia de seguridad de lo importante antes.

"@ -ForegroundColor Cyan
if (-not $Clave) { $Clave = (Read-Host '  Pega la clave de SIDCHG (prueba del mes o licencia)').Trim() }
if (-not $Clave) { Mal 'Sin clave no se puede continuar.' }
if ((Read-Host '  Escribe SI para continuar') -ne 'SI') { Write-Host '  Cancelado.'; Start-Sleep 2; exit }

$log = 'C:\ProgramData\cambiar-sid'; New-Item -ItemType Directory -Force $log | Out-Null
"$(Get-Date) $env:COMPUTERNAME SID antes: $(SidEquipo)" | Add-Content "$log\historial.txt"

Write-Host '  [*] Creando punto de restauracion...'
try {
  Enable-ComputerRestore -Drive 'C:\' -EA Stop
  Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' SystemRestorePointCreationFrequency 0 -Type DWord
  Checkpoint-Computer -Description 'Antes de cambiar SID' -RestorePointType MODIFY_SETTINGS -EA Stop
  Write-Host '  [OK] Punto de restauracion creado' -ForegroundColor Green
} catch { Write-Host "  [!] No se pudo crear el punto de restauracion: $($_.Exception.Message)" -ForegroundColor Yellow
  if ((Read-Host '  Continuar igualmente? (SI/no)') -ne 'SI') { exit } }

# El antivirus en tiempo real bloquea el cambio: excluir solo este programa
Copy-Item $exe "$log\sidchg64.exe" -Force
try { Add-MpPreference -ExclusionPath "$log\sidchg64.exe" -EA Stop; Add-MpPreference -ExclusionProcess "$log\sidchg64.exe" -EA Stop } catch {}

Write-Host '  [*] Cambiando el SID (el PC se reiniciara solo)...'
& "$log\sidchg64.exe" "/KEY=$Clave" /F /R 2>&1 | Tee-Object -Append "$log\sidchg.log"
$rc = $LASTEXITCODE
"$(Get-Date) sidchg salida: $rc" | Add-Content "$log\historial.txt"
if ($rc -ne 0) { Mal "SIDCHG devolvio el codigo $rc. Mira $log\sidchg.log (clave caducada o incorrecta, antivirus, etc.)." }
Write-Host "`n  [OK] En marcha. El PC se reinicia. Al volver, comprueba con:  whoami /user" -ForegroundColor Green
Start-Sleep 10
