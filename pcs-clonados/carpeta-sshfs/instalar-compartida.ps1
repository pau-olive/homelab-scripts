# ==========================================================
#  Carpeta compartida entre PCs clonados, por SSH (SSHFS-Win)
#
#  Los PCs clonados sin Sysprep tienen el mismo SID y Windows 11 24H2/25H2 rechaza el usuario y la
#  contrasena entre ellos al compartir carpetas (evento LsaSrv 6167). SSH no usa ese mecanismo, asi que
#  la carpeta del anfitrion se monta en los demas como unidad de red con SSHFS-Win y no le afecta.
#
#  Uso (doble clic en INSTALAR.cmd, acepta el aviso de administrador):
#   1. PRIMERO en el anfitrion (el PC cuyo nombre esta en config.psd1). Crea la carpeta compartida,
#      activa el servidor OpenSSH y genera en .\claves la clave de la red y la huella del anfitrion.
#   2. Copia esta carpeta (con .\claves) a los demas PCs y ejecuta INSTALAR.cmd en cada uno.
#
#  .\claves contiene una clave privada: no la subas a ningun sitio ni la dejes en un USB compartido.
# ==========================================================
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# --- Autoelevarse a administrador ---
$yo = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $yo.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
  exit
}

# --- Configuracion: config.psd1 junto al script (ver config.example.psd1) ---
$cfgFile = Join-Path $PSScriptRoot 'config.psd1'
if (-not (Test-Path $cfgFile)) { $cfgFile = Join-Path $PSScriptRoot 'config.example.psd1' }
$cfg = Import-PowerShellDataFile $cfgFile
$ANFITRION    = $cfg.Anfitrion            # nombre del PC que comparte
$ANFITRION_IP = $cfg.AnfitrionIP          # IP de respaldo si el nombre no resuelve (puede ir vacia)
$USUARIO_ANF  = $cfg.UsuarioAnfitrion     # usuario de Windows del anfitrion (administrador)
$CARPETA      = $cfg.Carpeta              # carpeta compartida en el anfitrion
$LETRA        = $cfg.Letra                # letra de unidad en todos los PCs
$ETIQUETA     = "Compartida $ANFITRION"

$dir    = 'C:\ProgramData\carpeta-sshfs'
$claves = Join-Path $PSScriptRoot 'claves'
New-Item -ItemType Directory -Force $dir, $claves | Out-Null
function Log($t) { Write-Host "[*] $t" -ForegroundColor Cyan }
function Fallo($t) { Write-Host "[X] $t" -ForegroundColor Red; Read-Host 'Enter para salir'; exit 1 }

# --- Pantalla grande de SOLUCIONADO (se lanza en la sesion del usuario) ---
@'
param([string]$texto = 'SOLUCIONADO', [string]$sub = '')
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
foreach ($s in [System.Windows.Forms.Screen]::AllScreens) {
  $f = New-Object System.Windows.Forms.Form
  $f.FormBorderStyle = 'None'; $f.StartPosition = 'Manual'; $f.Bounds = $s.Bounds
  $f.TopMost = $true; $f.BackColor = [System.Drawing.Color]::FromArgb(0,150,60)
  $l = New-Object System.Windows.Forms.Label
  $l.Dock = 'Fill'; $l.TextAlign = 'MiddleCenter'; $l.ForeColor = 'White'
  $l.Font = New-Object System.Drawing.Font('Segoe UI', [int]($s.Bounds.Height/7), [System.Drawing.FontStyle]::Bold)
  $l.Text = $texto
  $b = New-Object System.Windows.Forms.Label
  $b.Dock = 'Bottom'; $b.Height = 140; $b.TextAlign = 'MiddleCenter'; $b.ForeColor = 'White'
  $b.Font = New-Object System.Drawing.Font('Segoe UI', 26)
  $b.Text = "$sub`n(clic o Esc para cerrar)"
  $f.Controls.Add($l); $f.Controls.Add($b)
  $cerrar = { [System.Windows.Forms.Application]::Exit() }
  $f.Add_Click($cerrar); $l.Add_Click($cerrar); $b.Add_Click($cerrar)
  $f.KeyPreview = $true; $f.Add_KeyDown({ if ($_.KeyCode -eq 'Escape') { [System.Windows.Forms.Application]::Exit() } })
  $f.Show()
}
$t = New-Object System.Windows.Forms.Timer; $t.Interval = 60000; $t.Add_Tick({ [System.Windows.Forms.Application]::Exit() }); $t.Start()
[System.Windows.Forms.Application]::Run()
'@ | Set-Content -Encoding UTF8 "$dir\solucionado.ps1"

function EnSesionDelUsuario($nombre, $comando) {
  # Ejecuta un comando en el escritorio del usuario que tiene la sesion abierta
  $u = (Get-CimInstance Win32_ComputerSystem).UserName
  if (-not $u) { Log 'No hay nadie con sesion abierta; se hara al iniciar sesion.'; return }
  $a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass $comando"
  $p = New-ScheduledTaskPrincipal -UserId $u -LogonType Interactive
  Register-ScheduledTask -TaskName $nombre -Action $a -Principal $p -Force | Out-Null
  Start-ScheduledTask -TaskName $nombre
}

function TareaAlIniciarSesion {
  $a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$dir\conectar.ps1`""
  $p = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited
  Register-ScheduledTask -TaskName 'CarpetaSSHFS-Conectar' -Action $a -Trigger (New-ScheduledTaskTrigger -AtLogOn) -Principal $p -Force | Out-Null
}

$esAnfitrion = ($env:COMPUTERNAME -eq $ANFITRION)

if ($esAnfitrion) {
  # =============== ANFITRION ===============
  Log "Este es el anfitrion ($ANFITRION)"
  if (-not (Get-Service sshd -EA SilentlyContinue)) {
    Log 'Instalando el servidor OpenSSH con winget...'
    winget install --id Microsoft.OpenSSH.Preview -e --silent --accept-package-agreements --accept-source-agreements | Out-Null
  }
  Set-Service sshd -StartupType Automatic; Start-Service sshd
  if (-not (Get-NetFirewallRule -Name OpenSSH-Server-In-TCP -EA SilentlyContinue)) {
    New-NetFirewallRule -Name OpenSSH-Server-In-TCP -DisplayName 'OpenSSH Server' -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 -Profile Private,Domain | Out-Null
  }
  Get-NetConnectionProfile | Where-Object NetworkCategory -eq 'Public' | Set-NetConnectionProfile -NetworkCategory Private

  # Clave de la red: se genera una vez aqui y viaja con la carpeta a los demas PCs.
  # RSA y con nombre id_rsa porque es la clave que SSHFS-Win usa con \\sshfs.k\
  if (-not (Test-Path "$claves\id_rsa")) {
    Log 'Generando la clave de la red en .\claves'
    $keygen = Get-Command ssh-keygen.exe -EA SilentlyContinue
    if (-not $keygen) { Fallo 'No encuentro ssh-keygen.exe (Cliente OpenSSH de Windows).' }
    # '""' = contrasena vacia en Windows PowerShell 5.1 (el de INSTALAR.cmd)
    & $keygen.Source -q -t rsa -b 3072 -N '""' -C 'carpeta-sshfs' -f "$claves\id_rsa" | Out-Null
  }
  # Huella del anfitrion para que los clientes no acepten a ciegas otro equipo con el mismo nombre
  $nombres = @($ANFITRION.ToLower(), "$($ANFITRION.ToLower()).local") + @($ANFITRION_IP | Where-Object { $_ })
  Get-ChildItem 'C:\ProgramData\ssh\ssh_host_*_key.pub' | ForEach-Object {
    "$($nombres -join ',') $((Get-Content $_.FullName -Raw).Trim())"
  } | Set-Content -Encoding ascii "$claves\known_hosts"

  # Clave autorizada para el usuario administrador del anfitrion
  $ak = 'C:\ProgramData\ssh\administrators_authorized_keys'
  $pub = (Get-Content "$claves\id_rsa.pub" -Raw).Trim()
  if (-not (Test-Path $ak) -or -not (Select-String -Path $ak -SimpleMatch $pub -Quiet)) { Add-Content -Encoding ascii $ak $pub }
  icacls $ak /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' | Out-Null

  # Carpeta compartida, accesible tambien como ~\Compartida para el usuario de SSH
  New-Item -ItemType Directory -Force $CARPETA | Out-Null
  icacls $CARPETA /grant '*S-1-5-32-545:(OI)(CI)M' | Out-Null
  $enHome = "C:\Users\$USUARIO_ANF\Compartida"
  if (-not (Test-Path $enHome)) { cmd /c mklink /J $enHome $CARPETA | Out-Null }

  # La misma letra de unidad tambien en el anfitrion, para que las rutas coincidan en todos
  "subst ${LETRA}: /d 2>`$null; subst ${LETRA}: '$CARPETA'; try { (New-Object -ComObject Shell.Application).NameSpace('${LETRA}:\').Self.Name = '$ETIQUETA' } catch {}; if (`$args -contains 'abrir') { Start-Process explorer.exe ${LETRA}:\ }" |
    Set-Content -Encoding UTF8 "$dir\conectar.ps1"
  TareaAlIniciarSesion
  EnSesionDelUsuario 'CarpetaSSHFS-Aviso' "-Command `"& '$dir\conectar.ps1' abrir; & '$dir\solucionado.ps1' -sub '$ANFITRION comparte $CARPETA con los demas PCs'`""
  Log 'Listo. Copia ESTA carpeta (con .\claves) a los demas PCs y ejecuta INSTALAR.cmd en cada uno.'
} else {
  # =============== CLIENTE ===============
  if (-not (Test-Path "$claves\id_rsa") -or -not (Test-Path "$claves\known_hosts")) {
    Fallo "Faltan .\claves\id_rsa y .\claves\known_hosts: ejecuta primero INSTALAR.cmd en $ANFITRION y copia la carpeta desde alli."
  }
  if (-not (Test-Path 'C:\Program Files\SSHFS-Win\bin\sshfs.exe')) {
    Log 'Descargando e instalando WinFsp y SSHFS-Win...'
    if (-not (Get-Service WinFsp.Launcher -EA SilentlyContinue)) {
      Invoke-WebRequest 'https://github.com/winfsp/winfsp/releases/download/v2.1/winfsp-2.1.25156.msi' -OutFile "$dir\winfsp.msi"
      Start-Process msiexec -ArgumentList "/i `"$dir\winfsp.msi`" /qn /norestart" -Wait
    }
    Invoke-WebRequest 'https://github.com/winfsp/sshfs-win/releases/download/v3.5.20357/sshfs-win-3.5.20357-x64.msi' -OutFile "$dir\sshfs.msi"
    Start-Process msiexec -ArgumentList "/i `"$dir\sshfs.msi`" /qn /norestart" -Wait
  }

  # Clave y huella guardadas para cualquier usuario del PC (solo lectura para Usuarios)
  Copy-Item "$claves\id_rsa" "$dir\id_rsa" -Force
  icacls "$dir\id_rsa" /inheritance:r /grant '*S-1-5-18:F' /grant '*S-1-5-32-544:F' /grant '*S-1-5-32-545:R' | Out-Null
  Copy-Item "$claves\known_hosts" "$dir\known_hosts" -Force

  # Script que conecta la unidad al iniciar sesion (copia la clave al perfil del usuario: SSHFS-Win la busca ahi)
  @"
`$s = "`$env:USERPROFILE\.ssh"; New-Item -ItemType Directory -Force `$s | Out-Null
Copy-Item '$dir\id_rsa' "`$s\id_rsa" -Force
icacls "`$s\id_rsa" /inheritance:r /grant "`$(`$env:USERNAME):F" /grant '*S-1-5-18:F' | Out-Null
`$kh = Get-Content '$dir\known_hosts'
`$prev = if (Test-Path "`$s\known_hosts") { Get-Content "`$s\known_hosts" } else { @() }
`$kh | Where-Object { `$prev -notcontains `$_ } | Add-Content -Encoding ascii "`$s\known_hosts"
`$h = '$ANFITRION'
if ('$ANFITRION_IP' -and -not (Test-NetConnection `$h -Port 22 -InformationLevel Quiet -WarningAction SilentlyContinue)) { `$h = '$ANFITRION_IP' }
net use ${LETRA}: /delete /y 2>`$null | Out-Null
net use ${LETRA}: "\\sshfs.k\$USUARIO_ANF@`$h\Compartida" | Out-Null
try { (New-Object -ComObject Shell.Application).NameSpace('${LETRA}:\').Self.Name = '$ETIQUETA' } catch {}
if (`$args -contains 'abrir') { Start-Process explorer.exe ${LETRA}:\ }
"@ | Set-Content -Encoding UTF8 "$dir\conectar.ps1"

  TareaAlIniciarSesion
  EnSesionDelUsuario 'CarpetaSSHFS-Aviso' "-Command `"& '$dir\conectar.ps1' abrir; & '$dir\solucionado.ps1' -sub ('Carpeta de $ANFITRION abierta en ${LETRA}:  -  ' + `$env:COMPUTERNAME)`""
}

Write-Host ''
Write-Host "  LISTO en $env:COMPUTERNAME" -ForegroundColor Green
Start-Sleep 3
