# PCs con Windows clonados: compartir carpetas y cambiar el SID

Situación real: varios portátiles con Windows 11 clonados de una misma imagen **sin Sysprep**. Todos tienen el
mismo SID de equipo y, desde Windows 11 24H2/25H2, una carpeta compartida entre ellos pide usuario y contraseña y
dice que son incorrectos aunque no lo sean (evento `LsaSrv 6167`). Aquí hay cuatro salidas, de la más rápida a la
más definitiva. Todas se lanzan con doble clic en su `.cmd`, que pide permisos de administrador.

| Carpeta | Qué hace | Toca el sistema | Cuándo usarla |
|---|---|---|---|
| [carpeta-sshfs/](carpeta-sshfs/) | Monta la carpeta del anfitrión en los demás por **SSH** (SSHFS-Win) como unidad `Z:` | Instala OpenSSH Server en el anfitrión y WinFsp + SSHFS-Win en los demás | Hace falta ya, con contraseña y sin tocar el SID |
| [carpeta-invitado/](carpeta-invitado/) | Comparte una carpeta **sin contraseña** (cuenta de invitado de SMB) y la conecta en los demás como `Y:` | Política de invitado de SMB, reversible con la opción 3 | Red de confianza, datos no sensibles |
| [nuevo-sid/](nuevo-sid/) | **Sysprep** automatizado que cambia el SID conservando nombre, usuarios, archivos y programas | Mucho: Sysprep `/generalize` | Solución definitiva y gratuita |
| [cambiar-sid/](cambiar-sid/) | Cambia el SID con **SIDCHG** (Stratesave, de pago, no incluido) | Mucho | Si Sysprep no es posible |

## carpeta-sshfs

1. Copia `config.example.psd1` como `config.psd1` y pon el nombre del PC anfitrión, su usuario y la carpeta.
2. Ejecuta `INSTALAR.cmd` **primero en el anfitrión**: activa OpenSSH Server, crea la carpeta, genera la clave de la
   red en `claves\` y guarda allí la huella del anfitrión.
3. Copia la carpeta entera (con `claves\`) a los demás PCs y ejecuta `INSTALAR.cmd` en cada uno. La unidad se
   reconecta sola al iniciar sesión y al acabar sale una pantalla verde de «SOLUCIONADO».

`claves\` contiene una clave privada que da acceso a la carpeta: bórrala del USB al terminar.

## carpeta-invitado

`ARREGLAR-CARPETA-RED.cmd` muestra un menú: 1 en el PC que comparte (ruta de la carpeta), 2 en los que se conectan
(nombre del PC y de la carpeta), 3 para deshacerlo. Cualquiera de la misma red puede leer y escribir en esa carpeta.

## nuevo-sid

1. Haz copia de seguridad. **No** lo ejecutes en uno de los PCs (por ejemplo el anfitrión): basta con que todos
   tengan SID distinto.
2. `COMPROBAR.cmd` revisa sin cambiar nada: BitLocker, dominio o Entra ID, reinicio pendiente, espacio, apps de la
   Tienda que bloquean Sysprep... En verde, listo; en rojo, lo que hay que corregir; en azul, lo que arreglará solo.
3. `NUEVO-SID.cmd` (pide escribir SI) quita las apps que bloquean Sysprep, pausa la Tienda y Windows Update, genera
   un `unattend.xml` que se salta la configuración inicial y lanza Sysprep. El PC vuelve en 10-15 minutos con el
   mismo nombre y usuario.
4. Al iniciar sesión sale la verificación: verde con el SID de antes y el de ahora, o rojo si no cambió.
   `VERIFICAR.cmd` la repite cuando quieras.

Se pierden las contraseñas guardadas (navegador, Wi-Fi) y las apps de la Tienda que bloqueaban. Si Sysprep falla,
el script lo deshace y deja los logs en `C:\ProgramData\nuevo-sid\`.

## cambiar-sid

Descarga `sidchg64.exe` de https://www.stratesave.com/html/sidchg.html y déjalo junto al script. `VER-SID.cmd`
muestra el SID para compararlo entre PCs; `CAMBIAR-SID.cmd` crea un punto de restauración, pide la clave de SIDCHG
y cambia el SID (reinicia).
