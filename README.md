<p align="center"><img src="docs/cover.png" alt="Homelab scripts" width="100%"></p>

# Homelab scripts

Scripts de administración de mi servidor de casa y de los PCs que lo rodean: DNS dinámico, Oracle Cloud,
Minecraft, copias de seguridad, Syncthing, Jellyfin con GPU remota y Windows clonados. Cada uno resuelve un problema
que tuve de verdad y se puede usar por separado.

[![Licencia](https://img.shields.io/badge/licencia-MIT-blue)](LICENSE)
[![Bash](https://img.shields.io/badge/Bash-PowerShell-informational)](#tecnologías)
[![Estado](https://img.shields.io/badge/estado-en%20uso-brightgreen)](#estado-y-siguientes-pasos)

## Qué hace

| Carpeta | Script | Para qué |
|---|---|---|
| [dns/](dns/) | `ionos-ddns.sh` | DNS dinámico con la API de IONOS: actualiza el registro A cuando cambia la IP de casa |
| [oci/](oci/) | `oci-arm-reintentar.sh` | Reintenta desde cron crear la instancia ARM gratuita de Oracle Cloud hasta que hay capacidad y avisa por Telegram |
| [minecraft/](minecraft/) | `crafty-control.sh` | Lista, arranca, para y consulta servidores de Crafty Controller por su API |
| | `autoapagado-inactivo.sh` | Apaga el servidor por RCON tras N minutos sin jugadores (guardando el mundo) |
| [backup/](backup/) | `backup-rsync.sh` | Instantáneas diarias con rsync y enlaces duros (`--link-dest`) y rotación |
| [syncthing/](syncthing/) | `st-api`, `st-estado` | API REST de Syncthing desde la terminal y resumen de dispositivos y carpetas |
| [jellyfin/](jellyfin/) | `jellyfin-gpu-modo.sh` | Transcodifica en la GPU NVIDIA de otro PC (rffmpeg) cuando está encendido; si no, en la iGPU local |
| [windows/](windows/) | `remoto-powershell.sh` | Ejecuta un script de PowerShell en un Windows remoto por SSH sin problemas de comillas |
| [pcs-clonados/](pcs-clonados/) | 4 herramientas | Compartir carpetas entre Windows 11 clonados (mismo SID) y cambiar el SID con Sysprep |

## Capturas

Salida real de las pruebas en seco y contra servicios simulados (ver [Uso](#uso)):

<p align="center"><img src="docs/screenshots/01-pruebas.png" alt="Salida de los scripts" width="90%"></p>

## Arquitectura

```mermaid
flowchart LR
    subgraph Servidor["Servidor de casa (Linux)"]
        C["cron / systemd timers"]
        C --> D["ionos-ddns.sh"]
        C --> O["oci-arm-reintentar.sh"]
        C --> A["autoapagado-inactivo.sh"]
        C --> B["backup-rsync.sh"]
        C --> J["jellyfin-gpu-modo.sh"]
        K["Crafty (Docker)"]
        JF["Jellyfin (Docker)"]
    end
    D -- "API DNS" --> IONOS["IONOS"]
    O -- "API OCI" --> OCI["Oracle Cloud"]
    O -. aviso .-> TG["Telegram"]
    A -- "API + RCON" --> K
    J -- "API + rffmpeg" --> JF
    J -- "salud HTTP" --> G["PC con GPU NVIDIA"]
    JF -- "ffmpeg por SSH" --> G
    W["remoto-powershell.sh"] -- SSH --> PC["PCs con Windows"]
```

Todo es Bash con `curl` y fragmentos de Python 3 (solo biblioteca estándar) para el JSON. La configuración vive en
`~/.config/<script>.conf` (cada carpeta trae su `*.conf.example`) y el estado en `~/.local/state/`, nunca dentro
del script.

## Tecnologías

- Bash, Python 3 (biblioteca estándar), curl, rsync, cron y systemd timers
- APIs: IONOS DNS, Oracle Cloud (vía oci-arm-host-capacity), Crafty Controller 4, Jellyfin, Syncthing, Telegram
- Protocolo Source RCON de Minecraft
- PowerShell 5.1, OpenSSH para Windows, SSHFS-Win/WinFsp, Sysprep

## Puesta en marcha

Requisitos: Linux con `bash`, `curl`, `python3`; según el script, `rsync`, `php` (OCI) o `docker` (Jellyfin).

```bash
git clone https://github.com/pau-olive/homelab-scripts.git
cd homelab-scripts
cp dns/ionos-ddns.conf.example ~/.config/ionos-ddns.conf && chmod 600 ~/.config/ionos-ddns.conf
nano ~/.config/ionos-ddns.conf
dns/ionos-ddns.sh --init && dns/ionos-ddns.sh --dry-run
crontab -e    # */5 * * * * /ruta/homelab-scripts/dns/ionos-ddns.sh
```

Lo mismo con el resto: `crafty.conf.example`, `autoapagado.conf.example`, `oci-arm.conf.example` y
`jellyfin-gpu-modo.conf.example`. Las unidades de systemd de Jellyfin están en [jellyfin/](jellyfin/). La parte de
Windows tiene su propia guía en [pcs-clonados/README.md](pcs-clonados/README.md).

Todos los scripts que cambian algo tienen modo en seco (`--dry-run` o `DRY_RUN=1`) para ver qué harían.

## Uso

```text
$ dns/ionos-ddns.sh --dry-run
[seco] IP ninguna -> 203.0.113.7
[seco] PUT .../zones/zona-1/records/reg-9 {"name": "casa.ejemplo.com", "type": "A", "content": "203.0.113.7", ...}

$ minecraft/crafty-control.sh list
srv-1 | Survival
$ DRY_RUN=1 minecraft/autoapagado-inactivo.sh
[autoapagado] [seco] 16 min sin jugadores: mandaría stop por RCON

$ backup/backup-rsync.sh /srv/proyecto /mnt/backup/proyecto 14
[...] OK: 20K (aparente; lo nuevo real es menos gracias a los enlaces)

$ syncthing/st-estado
dispositivo ABCDEFG conectado tcp://198.51.100.2:22000 tcp-client
carpeta docs: idle | local 10 ficheros, 5 MB | global 10 ficheros | pendiente 0 ficheros

$ jellyfin/jellyfin-gpu-modo.sh status
preferencia: auto   estado: gpu   jellyfin HW: nvenc
nodo GPU: ok gpu libre

$ echo 'Get-Volume | ft' | windows/remoto-powershell.sh admin@pc-salon -i ~/.ssh/id_ed25519
```

## Estructura del repositorio

```
dns/          ionos-ddns.sh + ionos-ddns.conf.example
oci/          oci-arm-reintentar.sh + oci-arm.conf.example
minecraft/    crafty-control.sh, autoapagado-inactivo.sh y sus .conf.example
backup/       backup-rsync.sh
syncthing/    st-api, st-estado
jellyfin/     jellyfin-gpu-modo.sh, unidades .service/.timer y .conf.example
windows/      remoto-powershell.sh
pcs-clonados/ carpeta-sshfs/, carpeta-invitado/, nuevo-sid/, cambiar-sid/ (PowerShell + .cmd)
docs/         portada y capturas
```

## Decisiones técnicas

- **No llamar a la API si no hace falta.** `ionos-ddns.sh` guarda la última IP enviada y solo hace el `PUT` cuando
  cambia; en cron cada 5 minutos no gasta llamadas ni ensucia el log. Pide la IP a tres servicios distintos y valida
  que lo que vuelve es una IPv4 antes de usarla.
- **RCON en vez del ping de estado.** En servidores con mods el número de jugadores que da Crafty no siempre es
  fiable; `list` por RCON sí. El apagado también va por RCON (`stop`) para que el servidor guarde el mundo. El cliente
  RCON son 20 líneas de Python sin dependencias y puede ejecutarse dentro del contenedor si el puerto no está
  publicado.
- **Orden de los cambios en Jellyfin.** Al pasar a la GPU remota se añade primero el host a rffmpeg y luego se
  cambia el acelerador a NVENC; al volver, primero QSV y después se quita el host. Nunca hay una transcodificación
  pidiendo un acelerador que no tiene. La salud del nodo es una consulta HTTP barata cada 20 s, no una sesión SSH.
- **Instantáneas con enlaces duros.** Cada copia es un árbol completo navegable, pero lo que no cambió ocupa cero
  gracias a `--link-dest`; restaurar es copiar una carpeta.
- **Windows clonados: SSH en lugar de SMB.** El bloqueo del SID clonado está en la autenticación NTLM de SMB. Montar
  la carpeta por SSHFS lo esquiva sin tocar el SID; la clave de la red se genera en el anfitrión al instalar y viaja
  con la carpeta, junto con la huella del anfitrión para no aceptar a ciegas otro equipo.

## Estado y siguientes pasos

- Los scripts de Linux corren en mi servidor desde hace meses (DNS, OCI, Minecraft, Jellyfin) o los uso a mano
  (Syncthing, PowerShell remoto). Las herramientas de Windows se usaron con los portátiles clonados de la sala de ponentes de un evento.
- Las versiones publicadas leen la configuración de ficheros aparte en lugar de llevarla dentro; se probaron en seco
  y contra servicios simulados (API de IONOS, Crafty, Jellyfin y Syncthing, servidor RCON). Los scripts de Windows se
  han validado con el analizador de PowerShell, no en un aula nueva.
- `oci-arm-reintentar.sh` depende de que oci-arm-host-capacity siga funcionando con la API actual de OCI.

## Licencia

[MIT](LICENSE), Pau Olivé. oci-arm-host-capacity, SSHFS-Win, WinFsp y SIDCHG son de sus autores y no se incluyen.

## Autor

Pau Olivé - https://pau-olive.github.io - https://github.com/pau-olive
