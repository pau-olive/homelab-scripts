#!/usr/bin/env bash
# jellyfin-gpu-modo.sh - Jellyfin en un servidor pequeño que transcodifica en la GPU NVIDIA de otro equipo de la
# casa (rffmpeg + NVENC) cuando ese equipo está encendido y sano, y si no, en local con la iGPU Intel (QSV).
#
#   jellyfin-gpu-modo.sh auto     -> lo que ejecuta el timer cada 20 s: decide y aplica
#   jellyfin-gpu-modo.sh status   -> modo actual, salud del nodo GPU, hosts de rffmpeg
#   jellyfin-gpu-modo.sh on|off   -> on = auto (usar el nodo GPU cuando esté); off = siempre local (QSV)
#   jellyfin-gpu-modo.sh log [n]  -> últimas líneas del log de cambios
#
# Piezas que supone (ver README del repositorio):
#   - Jellyfin en Docker (imagen de linuxserver con el mod de rffmpeg), contenedor $JELLYFIN_CONTAINER.
#   - rffmpeg reenvía ffmpeg por SSH a $RF_HOST, el nodo GPU (o un túnel que llega a él).
#   - El nodo GPU expone una URL de salud ($NODO_SALUD_URL) que responde "ok ..." si puede transcodificar.
# Configuración en ~/.config/media-transcode/config (ver jellyfin-gpu-modo.conf.example).
set -u
DIR="${MEDIA_TRANSCODE_DIR:-$HOME/.config/media-transcode}"
# shellcheck disable=SC1091
[ -f "$DIR/config" ] && . "$DIR/config"
API="${JELLYFIN_API:-http://127.0.0.1:8096}"
KEY=$(cat "${JELLYFIN_KEY_FILE:-$DIR/jellyfin.key}" 2>/dev/null)
CONTENEDOR="${JELLYFIN_CONTAINER:-jellyfin}"
RF_HOST="${RF_HOST:-172.17.0.1}"
RF_NOMBRE="${RF_NOMBRE:-nodo-gpu}"
NODO_SALUD_URL="${NODO_SALUD_URL:-http://127.0.0.1:18891/salud-media}"
TIMER="${TIMER_UNIT:-jellyfin-gpu-modo.timer}"
PREF=$DIR/preferencia   # auto | off
ESTADO=$DIR/estado      # gpu | local
LOG=$DIR/cambios.log
mkdir -p "$DIR"
pref() { cat "$PREF" 2>/dev/null || echo auto; }
log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

rf() { docker exec "$CONTENEDOR" s6-setuidgid abc /usr/local/bin/rffmpeg "$@" 2>&1 | grep -v DeprecationWarning; }

salud_nodo() {  # sale 0 si el nodo GPU está sano; imprime el detalle
  # Una consulta HTTP barata cada 20 s en vez de abrir una sesión SSH o PowerShell en el nodo
  local r
  r=$(curl -sf -m 12 "$NODO_SALUD_URL" 2>/dev/null) || return 1
  case "$r" in ok*) echo "$r"; return 0 ;; *) echo "$r"; return 1 ;; esac
}

aplicar_jellyfin() {  # $1 = nvenc | qsv
  local modo=$1 cfg
  cfg=$(curl -sf -m 10 -H "X-Emby-Token: $KEY" "$API/System/Configuration/encoding") || { echo "jellyfin no responde"; return 1; }
  echo "$cfg" | MODO=$modo python3 -c '
import sys, json, os
d = json.load(sys.stdin); m = os.environ["MODO"]
d["HardwareAccelerationType"] = m
d["EnableHardwareEncoding"] = True
d["HardwareDecodingCodecs"] = ["h264","hevc","mpeg2video","vc1","vp8","vp9","av1"]
d["EnableDecodingColorDepth10Hevc"] = True
d["EnableDecodingColorDepth10Vp9"] = True
if m == "nvenc":
    d["EnableTonemapping"] = True        # tonemap_cuda en la GPU NVIDIA
    d["EnableVppTonemapping"] = False
    d["EnableEnhancedNvdecDecoder"] = True
else:
    d["EnableTonemapping"] = False       # sin OpenCL en el contenedor: tone mapping por VPP de Intel
    d["EnableVppTonemapping"] = True
    d["QsvDevice"] = ""
print(json.dumps(d))' > "$DIR/.enc.json" || return 1
  curl -sf -m 10 -X POST -H "X-Emby-Token: $KEY" -H 'Content-Type: application/json' \
    --data @"$DIR/.enc.json" "$API/System/Configuration/encoding" >/dev/null
}

modo_jellyfin() { curl -sf -m 10 -H "X-Emby-Token: $KEY" "$API/System/Configuration/encoding" | python3 -c 'import sys,json; print(json.load(sys.stdin)["HardwareAccelerationType"])' 2>/dev/null; }
host_en_rffmpeg() { rf status | grep -q "^$RF_HOST "; }

poner() {  # $1 = gpu | local
  # Orden importante: al pasar a GPU se añade el host antes de cambiar Jellyfin a NVENC; al volver a local se
  # cambia a QSV antes de quitar el host. Así nunca hay una transcodificación pidiendo un acelerador que no tiene.
  if [ "$1" = gpu ]; then
    host_en_rffmpeg || rf add --name "$RF_NOMBRE" --weight 1 "$RF_HOST" >/dev/null
    [ "$(modo_jellyfin)" = nvenc ] || aplicar_jellyfin nvenc || return 1
  else
    [ "$(modo_jellyfin)" = qsv ] || aplicar_jellyfin qsv || return 1
    if host_en_rffmpeg; then rf remove "$RF_HOST" >/dev/null; fi
  fi
  [ "$(cat "$ESTADO" 2>/dev/null)" = "$1" ] || log "modo -> $1 ${2:-}"
  echo "$1" > "$ESTADO"
}

case "${1:-status}" in
  auto)
    curl -sf -m 5 "$API/health" >/dev/null || exit 0   # Jellyfin arrancando: no tocar
    if [ "$(pref)" = off ]; then poner local "(preferencia off)"; exit; fi
    if det=$(salud_nodo); then poner gpu "($det)"; else poner local "(nodo GPU no disponible)"; fi ;;
  on)  echo auto > "$PREF"; log "preferencia -> auto (usar el nodo GPU)"; "$0" auto; "$0" status ;;
  off) echo off > "$PREF"; log "preferencia -> off (siempre local)"; "$0" auto; "$0" status ;;
  status)
    echo "preferencia: $(pref)   estado: $(cat "$ESTADO" 2>/dev/null)   jellyfin HW: $(modo_jellyfin)"
    if det=$(salud_nodo); then echo "nodo GPU: $det"; else echo "nodo GPU: no disponible (apagado, fuera de casa o túnel caído)"; fi
    rf status
    if systemctl --user is-active "$TIMER" >/dev/null 2>&1 || systemctl is-active "$TIMER" >/dev/null 2>&1; then
      echo "timer: activo"; else echo "timer: PARADO"; fi ;;
  log) tail -n "${2:-20}" "$LOG" ;;
  *) sed -n '2,10p' "$0"; exit 1 ;;
esac
