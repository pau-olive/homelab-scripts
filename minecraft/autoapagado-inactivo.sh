#!/usr/bin/env bash
# autoapagado-inactivo.sh - apaga un servidor de Minecraft de Crafty cuando lleva N minutos sin jugadores.
# Pensado para cron cada minuto:   * * * * * /ruta/autoapagado-inactivo.sh >> /tmp/autoapagado.log 2>&1
#
# Cuenta los jugadores por RCON (`list`), que funciona también en servidores con mods donde el ping de estado
# de Crafty no siempre da el número, y manda `stop` por RCON para que el servidor guarde el mundo al cerrar.
#
# Configuración: ~/.config/crafty.conf (CRAFTY_URL, CRAFTY_TOKEN) y ~/.config/autoapagado.conf:
#   SERVER_ID        id del servidor en Crafty (crafty-control.sh list)
#   IDLE_MINUTES     minutos sin jugadores antes de apagar (15)
#   RCON_HOST/RCON_PORT/RCON_PASSWORD   RCON del servidor (enable-rcon=true en server.properties)
#   RCON_DOCKER      si el puerto RCON solo existe dentro del contenedor de Crafty, su nombre
#                    (se ejecuta el cliente RCON con docker exec dentro del contenedor, con RCON_DOCKER_PYTHON,
#                    por defecto python3; en la imagen oficial de Crafty: /crafty/.venv/bin/python3)
# Con DRY_RUN=1 dice lo que haría sin apagar nada.
set -uo pipefail
for c in "${CRAFTY_CONF:-$HOME/.config/crafty.conf}" "${AUTOAPAGADO_CONF:-$HOME/.config/autoapagado.conf}"; do
  # shellcheck disable=SC1090
  [[ -f "$c" ]] && source "$c"
done
CRAFTY_URL="${CRAFTY_URL:-https://localhost:8443}"
: "${CRAFTY_TOKEN:?define CRAFTY_TOKEN}" "${SERVER_ID:?define SERVER_ID}" "${RCON_PASSWORD:?define RCON_PASSWORD}"
IDLE_MINUTES="${IDLE_MINUTES:-15}"
RCON_HOST="${RCON_HOST:-127.0.0.1}"
RCON_PORT="${RCON_PORT:-25575}"
RCON_DOCKER="${RCON_DOCKER:-}"
IDLE_FILE="${XDG_RUNTIME_DIR:-/tmp}/autoapagado-$SERVER_ID.idle"
DRY_RUN="${DRY_RUN:-0}"
log() { echo "[$(date '+%F %T')] [autoapagado] $*"; }

# Cliente RCON mínimo (protocolo Source RCON). Imprime la respuesta, o -1 si no conecta.
RCON_PY='
import socket, struct, sys
host, port, pwd, cmd = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
def send(s, rid, typ, body):
    p = struct.pack("<ii", rid, typ) + body.encode() + b"\x00\x00"
    s.sendall(struct.pack("<i", len(p)) + p)
def recv(s):
    n = struct.unpack("<i", s.recv(4))[0]
    data = b""
    while len(data) < n:
        data += s.recv(n - len(data))
    return data
try:
    s = socket.create_connection((host, port), timeout=5)
    send(s, 1, 3, pwd)
    if struct.unpack("<i", recv(s)[:4])[0] == -1:
        print("-1"); sys.exit()
    send(s, 2, 2, cmd)
    print(recv(s)[8:-2].decode("utf-8", "ignore"))
    s.close()
except Exception:
    print("-1")
'
rcon() {  # rcon <orden>
  if [[ -n "$RCON_DOCKER" ]]; then
    docker exec -i "$RCON_DOCKER" "${RCON_DOCKER_PYTHON:-python3}" -c "$RCON_PY" "$RCON_HOST" "$RCON_PORT" "$RCON_PASSWORD" "$1"
  else
    python3 -c "$RCON_PY" "$RCON_HOST" "$RCON_PORT" "$RCON_PASSWORD" "$1"
  fi
}

running=$(curl -sk --max-time 10 -H "Authorization: Bearer $CRAFTY_TOKEN" \
  "$CRAFTY_URL/api/v2/servers/$SERVER_ID/stats/" 2>/dev/null |
  python3 -c 'import sys, json; print(json.load(sys.stdin).get("data", {}).get("running", False))' 2>/dev/null)
if [[ "$running" != "True" ]]; then
  rm -f "$IDLE_FILE"; [[ "$DRY_RUN" == 1 ]] && log "servidor parado o Crafty no responde: nada que hacer"
  exit 0
fi

respuesta=$(rcon list)
if [[ "$respuesta" == "-1" ]]; then
  log "RCON no responde: no se toca nada"; exit 0
fi
# "There are 0 of a max of 20 players online: ..."
jugadores=$(sed -nE 's/.*There are ([0-9]+).*/\1/p' <<< "$respuesta")
jugadores="${jugadores:-0}"

if [[ "$jugadores" != 0 ]]; then
  rm -f "$IDLE_FILE"; [[ "$DRY_RUN" == 1 ]] && log "$jugadores jugadores conectados"
  exit 0
fi
[[ -f "$IDLE_FILE" ]] || { date +%s > "$IDLE_FILE"; log "sin jugadores: empieza la cuenta de $IDLE_MINUTES min"; exit 0; }
minutos=$(( ($(date +%s) - $(cat "$IDLE_FILE")) / 60 ))
if (( minutos >= IDLE_MINUTES )); then
  if [[ "$DRY_RUN" == 1 ]]; then log "[seco] $minutos min sin jugadores: mandaría stop por RCON"; exit 0; fi
  log "$minutos min sin jugadores: stop por RCON (guarda el mundo y cierra)"
  rcon stop > /dev/null
  rm -f "$IDLE_FILE"
elif [[ "$DRY_RUN" == 1 ]]; then
  log "$minutos/$IDLE_MINUTES min sin jugadores"
fi
