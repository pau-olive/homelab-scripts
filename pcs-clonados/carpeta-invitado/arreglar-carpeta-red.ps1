<#
  ARREGLO CARPETA COMPARTIDA ENTRE PCs CLONADOS (mismo SID, error 6167 / "contrasena incorrecta")
  Windows 11 24H2/25H2 rechaza el usuario+contrasena entre clones. Este script comparte la carpeta
  SIN usuario (acceso anonimo solo a ESA carpeta), que no pasa por esa comprobacion.

  Uso sin parametros: sale un menu.
    1 = Este PC COMPARTE una carpeta
    2 = Este PC SE CONECTA a la carpeta de otro PC
    3 = Deshacer todo lo que hizo este script en este PC
  Con parametros:
    -Modo Compartir -Carpeta C:\Compartida -Nombre Compartida
    -Modo Conectar  -Equipo PC-1 -Nombre Compartida -Letra Y
    -Modo Deshacer

  AVISO: cualquiera de la misma red podra leer y escribir en esa carpeta (sin contrasena).
  No compartas carpetas con datos sensibles. Las demas carpetas del PC siguen protegidas.
#>
param([ValidateSet('Compartir','Conectar','Deshacer','')][string]$Modo = '',
      [string]$Carpeta = '', [string]$Nombre = '', [string]$Equipo = '', [string]$Letra = 'Y', [switch]$SinAviso)

$yo = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $yo.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  $a = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
  if ($Modo) { $a += " -Modo $Modo" }; if ($Carpeta) { $a += " -Carpeta `"$Carpeta`"" }; if ($Nombre) { $a += " -Nombre `"$Nombre`"" }
  if ($Equipo) { $a += " -Equipo `"$Equipo`"" }; $a += " -Letra $Letra"
  Start-Process powershell.exe -Verb RunAs -ArgumentList $a; exit
}
$ErrorActionPreference = 'Stop'
$dir = 'C:\ProgramData\carpeta-red'; New-Item -ItemType Directory -Force $dir | Out-Null
$estado = "$dir\estado.json"
$srv = 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters'
$lsa = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'
function Ok($t) { Write-Host "  [OK] $t" -ForegroundColor Green }
function Info($t) { Write-Host "  [*] $t" -ForegroundColor Cyan }

if (-not $Modo) {
  Clear-Host
  Write-Host "`n  CARPETA COMPARTIDA ENTRE PCs CLONADOS`n" -ForegroundColor Yellow
  Write-Host "  1) Este PC COMPARTE una carpeta"
  Write-Host "  2) Este PC SE CONECTA a la carpeta de otro PC"
  Write-Host "  3) Deshacer los cambios de este script en este PC`n"
  switch (Read-Host '  Elige 1, 2 o 3') { '1' { $Modo = 'Compartir' } '2' { $Modo = 'Conectar' } '3' { $Modo = 'Deshacer' } default { exit } }
}

# Guardar como estaba el PC la primera vez (para poder deshacer)
if (-not (Test-Path $estado) -and $Modo -ne 'Deshacer') {
  [pscustomobject]@{
    RestrictNullSessAccess    = (Get-ItemProperty $srv -EA SilentlyContinue).RestrictNullSessAccess
    NullSessionShares         = (Get-ItemProperty $srv -EA SilentlyContinue).NullSessionShares
    everyoneincludesanonymous = (Get-ItemProperty $lsa).everyoneincludesanonymous
    ServidorFirma             = (Get-SmbServerConfiguration).RequireSecuritySignature
    ClienteFirma              = (Get-SmbClientConfiguration).RequireSecuritySignature
    Compartidas = @(); Conexiones = @()
  } | ConvertTo-Json | Set-Content $estado
}
$e = if (Test-Path $estado) { Get-Content $estado -Raw | ConvertFrom-Json } else { $null }

function Mostrar-Solucionado($sub) {
  if ($SinAviso) { return }
  Add-Type -AssemblyName System.Windows.Forms, System.Drawing
  $f = New-Object Windows.Forms.Form
  $f.FormBorderStyle = 'None'; $f.WindowState = 'Maximized'; $f.TopMost = $true; $f.BackColor = [Drawing.Color]::FromArgb(0,150,60)
  $l = New-Object Windows.Forms.Label; $l.Dock = 'Fill'; $l.TextAlign = 'MiddleCenter'; $l.ForeColor = 'White'
  $l.Font = New-Object Drawing.Font('Segoe UI', 90, [Drawing.FontStyle]::Bold); $l.Text = "SOLUCIONADO"
  $b = New-Object Windows.Forms.Label; $b.Dock = 'Bottom'; $b.Height = 140; $b.TextAlign = 'MiddleCenter'; $b.ForeColor = 'White'
  $b.Font = New-Object Drawing.Font('Segoe UI', 24); $b.Text = "$sub`n(clic para cerrar)"
  $f.Controls.Add($l); $f.Controls.Add($b); $l.Add_Click({ $f.Close() }); $b.Add_Click({ $f.Close() }); $f.Add_Click({ $f.Close() })
  [void]$f.ShowDialog()
}

switch ($Modo) {
'Compartir' {
  if (-not $Carpeta) { $Carpeta = Read-Host '  Ruta de la carpeta a compartir (ej. C:\Compartida)' }
  if (-not $Nombre)  { $Nombre = Split-Path $Carpeta -Leaf }
  New-Item -ItemType Directory -Force $Carpeta | Out-Null
  Info "Compartiendo $Carpeta como \\$env:COMPUTERNAME\$Nombre"
  if (-not (Get-SmbShare -Name $Nombre -EA SilentlyContinue)) { New-SmbShare -Name $Nombre -Path $Carpeta | Out-Null; $nueva = $true } else { $nueva = $false }
  Grant-SmbShareAccess -Name $Nombre -AccountName '*S-1-1-0' -AccessRight Full -Force | Out-Null   # Todos
  Grant-SmbShareAccess -Name $Nombre -AccountName '*S-1-5-7' -AccessRight Full -Force | Out-Null   # Anonimo
  icacls $Carpeta /grant '*S-1-1-0:(OI)(CI)M' '*S-1-5-7:(OI)(CI)M' | Out-Null
  # Solo ESTA carpeta admite acceso anonimo; el resto del PC sigue cerrado
  Set-ItemProperty $srv RestrictNullSessAccess 1 -Type DWord
  $lista = @((Get-ItemProperty $srv -EA SilentlyContinue).NullSessionShares) | ? { $_ }
  if ($lista -notcontains $Nombre) { Set-ItemProperty $srv NullSessionShares (@($lista) + $Nombre) -Type MultiString }
  Set-ItemProperty $lsa everyoneincludesanonymous 1 -Type DWord
  Set-SmbServerConfiguration -RequireSecuritySignature $false -Force
  Get-NetConnectionProfile | ? NetworkCategory -eq 'Public' | Set-NetConnectionProfile -NetworkCategory Private
  Get-NetFirewallRule -Group '@FirewallAPI.dll,-28502' -EA SilentlyContinue | ? { $_.Profile -match 'Private|Any' } | Enable-NetFirewallRule
  $e.Compartidas = @(@($e.Compartidas) + [pscustomobject]@{ Nombre = $Nombre; Carpeta = $Carpeta; Nueva = $nueva }); $e | ConvertTo-Json -Depth 4 | Set-Content $estado
  $ips = (Get-NetIPAddress -AddressFamily IPv4 | ? { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254*' }).IPAddress -join ', '
  Ok "Listo. Los demas PCs se conectan a \\$env:COMPUTERNAME\$Nombre  (IP: $ips)"
  $s = (New-Object -ComObject WScript.Shell).CreateShortcut("C:\Users\Public\Desktop\$Nombre.lnk"); $s.TargetPath = $Carpeta; $s.Save()
  Start-Process explorer.exe $Carpeta
  Mostrar-Solucionado "$env:COMPUTERNAME comparte $Nombre  -  IP: $ips"
}
'Conectar' {
  if (-not $Equipo) { $Equipo = Read-Host '  Nombre o IP del PC que comparte (ej. PC-1)' }
  if (-not $Nombre) { $Nombre = Read-Host '  Nombre de la carpeta compartida (ej. Compartida)' }
  $Letra = $Letra.TrimEnd(':').ToUpper()
  Set-SmbClientConfiguration -RequireSecuritySignature $false -Force
  $ruta = "\\$Equipo\$Nombre"
  # Conexion sin usuario (anonima) al iniciar sesion cualquier usuario
  @"
@echo off
net use $($Letra): /delete /y >nul 2>&1
net use \\$Equipo\IPC`$ /delete /y >nul 2>&1
net use $($Letra): $ruta "" /user:"" /persistent:no >nul 2>&1
"@ | Set-Content -Encoding ascii "$dir\conectar-$Nombre.cmd"
  $tarea = "CarpetaRed-$Nombre"
  $t1 = New-ScheduledTaskTrigger -AtLogOn
  $t2 = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5)
  $acc = New-ScheduledTaskAction -Execute 'cmd.exe' -Argument "/c if not exist $($Letra):\ `"$dir\conectar-$Nombre.cmd`""
  Register-ScheduledTask -TaskName $tarea -Action $acc -Trigger $t1,$t2 -Principal (New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited) -Force | Out-Null
  $s = (New-Object -ComObject WScript.Shell).CreateShortcut("C:\Users\Public\Desktop\$Nombre ($Equipo).lnk"); $s.TargetPath = "$($Letra):\"; $s.Save()
  $e.Conexiones = @(@($e.Conexiones) + [pscustomobject]@{ Nombre = $Nombre; Equipo = $Equipo; Letra = $Letra; Tarea = $tarea }); $e | ConvertTo-Json -Depth 4 | Set-Content $estado
  # Conectar ya en la sesion del usuario (el script corre como admin, por eso se hace con la tarea)
  Start-ScheduledTask -TaskName $tarea; Start-Sleep 6
  $u = (Get-CimInstance Win32_ComputerSystem).UserName
  Info "Comprobando acceso a $ruta ..."
  cmd /c "net use $ruta `"`" /user:`"`" >nul 2>&1"
  if (Test-Path $ruta) {
    cmd /c "net use $ruta /delete /y >nul 2>&1"
    Ok "Conectado: unidad $($Letra): = $ruta  (acceso directo en el escritorio)"
    $a = New-ScheduledTaskAction -Execute 'explorer.exe' -Argument "$($Letra):\"
    Register-ScheduledTask -TaskName 'CarpetaRed-Abrir' -Action $a -Principal (New-ScheduledTaskPrincipal -UserId $u -LogonType Interactive) -Force | Out-Null
    Start-ScheduledTask 'CarpetaRed-Abrir'; Start-Sleep 2; Unregister-ScheduledTask 'CarpetaRed-Abrir' -Confirm:$false
    Mostrar-Solucionado "$($Letra): conectada a $ruta"
  } else {
    Write-Host "  [X] No se puede llegar a $ruta. Comprueba que ese PC esta encendido, en la misma red y que alli se ejecuto la opcion 1." -ForegroundColor Red
    Read-Host '  Pulsa Enter para salir'
  }
}
'Deshacer' {
  if (-not $e) { Write-Host '  Nada que deshacer.'; Start-Sleep 3; exit }
  foreach ($c in @($e.Conexiones)) {
    Unregister-ScheduledTask -TaskName $c.Tarea -Confirm:$false -EA SilentlyContinue
    Remove-Item "C:\Users\Public\Desktop\$($c.Nombre) ($($c.Equipo)).lnk", "$dir\conectar-$($c.Nombre).cmd" -EA SilentlyContinue
    Info "Quitada conexion $($c.Letra): (se desconecta al cerrar sesion)"
  }
  foreach ($c in @($e.Compartidas)) {
    if ($c.Nueva) { Remove-SmbShare -Name $c.Nombre -Force -EA SilentlyContinue }
    else { Revoke-SmbShareAccess -Name $c.Nombre -AccountName '*S-1-5-7' -Force -EA SilentlyContinue | Out-Null }
    icacls $c.Carpeta /remove '*S-1-5-7' | Out-Null
    Remove-Item "C:\Users\Public\Desktop\$($c.Nombre).lnk" -EA SilentlyContinue
    Info "Quitado el acceso anonimo a $($c.Carpeta)"
  }
  function Poner($k, $n, $v, $t) { if ($null -eq $v) { Remove-ItemProperty $k $n -EA SilentlyContinue } else { Set-ItemProperty $k $n $v -Type $t } }
  Poner $srv RestrictNullSessAccess $e.RestrictNullSessAccess DWord
  Poner $srv NullSessionShares $e.NullSessionShares MultiString
  Poner $lsa everyoneincludesanonymous $e.everyoneincludesanonymous DWord
  Set-SmbServerConfiguration -RequireSecuritySignature ([bool]$e.ServidorFirma) -Force
  Set-SmbClientConfiguration -RequireSecuritySignature ([bool]$e.ClienteFirma) -Force
  Remove-Item $estado
  Ok 'Todo como estaba.'; Start-Sleep 3
}
}
