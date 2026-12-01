<#
  VERIFICAR el cambio de SID (nuevo-sid v2). Solo mira, no cambia nada.
  Se ejecuta sola al iniciar sesion la primera vez tras Sysprep, y a mano con VERIFICAR.cmd.
  Verde = SID cambiado. Rojo = no ha cambiado. Log: C:\ProgramData\nuevo-sid\verificar.log
#>
param([switch]$SinVentana)
$dir = 'C:\ProgramData\nuevo-sid'
$antes = (Get-Content "$dir\sid-antes.txt" -EA SilentlyContinue | Select-Object -First 1)
$ahora = (Get-LocalUser | Select-Object -First 1).SID.AccountDomainSid.Value
$usuario = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$ok = [bool]($antes -and $ahora -and $antes -ne $ahora -and $usuario -like "$ahora-*")

$txt = "Equipo:  $env:COMPUTERNAME`r`nANTES:   $antes`r`nAHORA:   $ahora`r`nUsuario: $env:USERNAME  $usuario"
if (-not $antes) { $txt += "`r`n(no se encuentra el SID de antes: $dir\sid-antes.txt)" }
"$(Get-Date -f 'yyyy-MM-dd HH:mm:ss') VERIFICAR $(if($ok){'SID CAMBIADO'}else{'SID NO CAMBIADO'})`r`n$txt" | Add-Content "$dir\verificar.log" -EA SilentlyContinue
if ($SinVentana) { "$(if($ok){'SID CAMBIADO'}else{'SID NO CAMBIADO'})`r`n$txt"; exit }

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$f = New-Object Windows.Forms.Form
$f.FormBorderStyle = 'None'; $f.WindowState = 'Maximized'; $f.TopMost = $true
$f.BackColor = if ($ok) { [Drawing.Color]::FromArgb(0,130,55) } else { [Drawing.Color]::FromArgb(180,30,30) }
$l = New-Object Windows.Forms.Label; $l.Dock = 'Fill'; $l.TextAlign = 'MiddleCenter'; $l.ForeColor = 'White'
$l.Font = New-Object Drawing.Font('Consolas', 20, [Drawing.FontStyle]::Bold)
$l.Text = "$(if($ok){'SID CAMBIADO'}else{'EL SID NO HA CAMBIADO'})`r`n`r`n$txt`r`n`r`n(clic para cerrar)"
$f.Controls.Add($l); $l.Add_Click({ $f.Close() }); $f.Add_Click({ $f.Close() })
[void]$f.ShowDialog()
