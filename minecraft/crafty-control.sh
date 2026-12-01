#!/usr/bin/env bash
# crafty-control.sh - controla servidores de Minecraft de Crafty Controller 4 por su API REST.
#
#   crafty-control.sh list                 -> id | nombre de cada servidor
#   crafty-control.sh status  <id>         -> running=True/False players=N
#   crafty-control.sh start|stop|restart <id>
#
# Configuración en ~/.config/crafty.conf (ver crafty.conf.example) o por entorno:
#   CRAFTY_URL   (por defecto https://localhost:8443)
#   CRAFTY_TOKEN token de API de un usuario de Crafty (Panel -> usuario -> API Keys)
# Con CRAFTY_DRY_RUN=1 las acciones start/stop/restart solo se muestran.
set -euo pipefail
CONF="${CRAFTY_CONF:-$HOME/.config/crafty.conf}"
# shellcheck disable=SC1090
[[ -f "$CONF" ]] && source "$CONF"
CRAFTY_URL="${CRAFTY_URL:-https://localhost:8443}"
CRAFTY_TOKEN="${CRAFTY_TOKEN:?define CRAFTY_TOKEN en $CONF o en el entorno}"

api() {  # api METODO RUTA  (Crafty usa certificado autofirmado en local: -k)
  curl -sk --max-time 15 -X "$1" -H "Authorization: Bearer $CRAFTY_TOKEN" \
       -H "Content-Type: application/json" "$CRAFTY_URL/api/v2/$2"
}
necesita_id() { [[ -n "${1:-}" ]] || { echo "Falta el id del servidor (mira: $0 list)" >&2; exit 1; }; }

case "${1:-}" in
  list)
    api GET servers/ | python3 -c '
import sys, json
for s in json.load(sys.stdin).get("data", []):
    print(s["server_id"], "|", s["server_name"])'
    ;;
  status)
    necesita_id "${2:-}"
    api GET "servers/$2/stats/" | python3 -c '
import sys, json
d = json.load(sys.stdin).get("data", {})
print("running={} players={}".format(d.get("running", False), d.get("online", 0)))'
    ;;
  start|stop|restart)
    necesita_id "${2:-}"
    if [[ "${CRAFTY_DRY_RUN:-0}" == 1 ]]; then echo "[seco] POST $CRAFTY_URL/api/v2/servers/$2/action/${1}_server/"; exit 0; fi
    api POST "servers/$2/action/${1}_server/" | python3 -c 'import sys, json; print(json.load(sys.stdin).get("status", "?"))'
    ;;
  *)
    sed -n '2,8p' "$0"; exit 1 ;;
esac
