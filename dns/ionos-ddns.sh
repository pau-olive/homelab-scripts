#!/usr/bin/env bash
# ionos-ddns.sh - DNS dinámico con la API de IONOS: actualiza el registro A de un dominio cuando cambia la IP
# pública de casa. Pensado para cron cada 5 minutos; si la IP no ha cambiado no hace ninguna llamada a IONOS.
#
# Configuración (una sola vez):
#   1. Crea una API key en https://developer.hosting.ionos.com/ (formato prefijo.secreto).
#   2. Crea ~/.config/ionos-ddns.conf (ver ionos-ddns.conf.example) con IONOS_API_KEY e IONOS_DOMAIN.
#   3. ./ionos-ddns.sh --init     -> busca la zona y el registro A y guarda sus IDs en el .conf
#   4. ./ionos-ddns.sh --force    -> primera actualización
#   cron:  */5 * * * * /ruta/ionos-ddns.sh >> ~/.local/state/ionos-ddns/cron.log 2>&1
#
# Otras órdenes: --status (IP pública, último IP enviado y lo que resuelve el DNS) y --dry-run (dice qué haría).
set -euo pipefail

CONF_FILE="${IONOS_DDNS_CONF:-$HOME/.config/ionos-ddns.conf}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/ionos-ddns"
IP_CACHE="$STATE_DIR/last-ip"
LOG="$STATE_DIR/ionos-ddns.log"
MAX_LOG_LINES=500
API="${IONOS_API_URL:-https://api.hosting.ionos.com/dns/v1}"
mkdir -p "$STATE_DIR"

# shellcheck disable=SC1090
[[ -f "$CONF_FILE" ]] && source "$CONF_FILE"
IONOS_API_KEY="${IONOS_API_KEY:-}"
IONOS_DOMAIN="${IONOS_DOMAIN:-}"
IONOS_ZONE_ID="${IONOS_ZONE_ID:-}"
IONOS_RECORD_ID="${IONOS_RECORD_ID:-}"
DRY_RUN=0

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG"
    local lines; lines=$(wc -l < "$LOG" 2>/dev/null || echo 0)
    if [[ "$lines" -gt "$MAX_LOG_LINES" ]]; then
        tail -n $((MAX_LOG_LINES / 2)) "$LOG" > "${LOG}.tmp" && mv "${LOG}.tmp" "$LOG"
    fi
}

get_public_ip() {
    local u ip
    for u in ${PUBLIC_IP_URLS:-https://api.ipify.org https://checkip.amazonaws.com https://icanhazip.com}; do
        ip=$(curl -sf --max-time 10 "$u" 2>/dev/null | tr -d '[:space:]') || continue
        [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] && { echo "$ip"; return 0; }
    done
    return 1
}

ionos_api() {
    local method="$1" path="$2"; shift 2
    curl -sf --max-time 15 -X "$method" \
        -H "X-API-Key: $IONOS_API_KEY" -H "Content-Type: application/json" \
        "$API/$path" "$@"
}

save_conf() {
    umask 077
    cat > "$CONF_FILE" <<EOF
IONOS_API_KEY=${IONOS_API_KEY}
IONOS_DOMAIN=${IONOS_DOMAIN}
IONOS_ZONE_ID=${IONOS_ZONE_ID}
IONOS_RECORD_ID=${IONOS_RECORD_ID}
EOF
    log "Configuración guardada en $CONF_FILE"
}

cmd_init() {
    [[ -n "$IONOS_API_KEY" && -n "$IONOS_DOMAIN" ]] || { echo "ERROR: define IONOS_API_KEY e IONOS_DOMAIN en $CONF_FILE"; exit 1; }
    echo "=== Buscando la zona de $IONOS_DOMAIN ==="
    IONOS_ZONE_ID=$(ionos_api GET zones | DOMAIN="$IONOS_DOMAIN" python3 -c '
import json, os, sys
d = os.environ["DOMAIN"]
# la zona es el dominio o el sufijo más largo que coincida (sub.ejemplo.com -> ejemplo.com)
zs = [z for z in json.load(sys.stdin) if d == z["name"] or d.endswith("." + z["name"])]
zs.sort(key=lambda z: len(z["name"]), reverse=True)
print(zs[0]["id"] if zs else "")')
    [[ -n "$IONOS_ZONE_ID" ]] || { echo "ERROR: no hay ninguna zona en IONOS para $IONOS_DOMAIN"; exit 1; }
    echo "Zona: $IONOS_ZONE_ID"

    echo "=== Buscando el registro A de $IONOS_DOMAIN ==="
    IONOS_RECORD_ID=$(ionos_api GET "zones/$IONOS_ZONE_ID" | DOMAIN="$IONOS_DOMAIN" python3 -c '
import json, os, sys
d = os.environ["DOMAIN"]
for r in json.load(sys.stdin).get("records", []):
    if r["type"] == "A" and r["name"] == d:
        print(r["id"]); break')
    [[ -n "$IONOS_RECORD_ID" ]] || { echo "ERROR: no hay registro A para $IONOS_DOMAIN: créalo primero en IONOS"; exit 1; }
    echo "Registro: $IONOS_RECORD_ID"
    save_conf
    echo "=== Listo. Prueba con: $0 --force ==="
}

cmd_update() {
    if [[ -z "$IONOS_API_KEY" || -z "$IONOS_ZONE_ID" || -z "$IONOS_RECORD_ID" ]]; then
        exit 0   # sin configurar todavía: en cron, silencio
    fi
    local current_ip last_ip=""
    current_ip=$(get_public_ip) || { log "ERROR: no se pudo obtener la IP pública"; exit 1; }
    [[ -f "$IP_CACHE" ]] && last_ip=$(cat "$IP_CACHE")
    if [[ "$current_ip" == "$last_ip" && "$DRY_RUN" != 1 ]]; then exit 0; fi

    local payload
    payload=$(DOMAIN="$IONOS_DOMAIN" IP="$current_ip" python3 -c '
import json, os
print(json.dumps({"name": os.environ["DOMAIN"], "type": "A", "content": os.environ["IP"],
                  "ttl": 300, "prio": 0, "disabled": False}))')
    if [[ "$DRY_RUN" == 1 ]]; then
        echo "[seco] IP ${last_ip:-ninguna} -> $current_ip"
        echo "[seco] PUT $API/zones/$IONOS_ZONE_ID/records/$IONOS_RECORD_ID $payload"
        return 0
    fi
    log "IP cambió: ${last_ip:-ninguna} -> $current_ip. Actualizando $IONOS_DOMAIN..."
    if ionos_api PUT "zones/$IONOS_ZONE_ID/records/$IONOS_RECORD_ID" -d "$payload" > /dev/null; then
        echo "$current_ip" > "$IP_CACHE"
        log "OK: DNS actualizado a $current_ip"
    else
        log "ERROR: falló la actualización. Revisa las credenciales de $CONF_FILE"
        exit 1
    fi
}

case "${1:-}" in
    --init)    cmd_init ;;
    --force)   rm -f "$IP_CACHE"; cmd_update ;;
    --dry-run) DRY_RUN=1; cmd_update ;;
    --status)
        echo "IP pública:          $(get_public_ip || echo 'no disponible')"
        echo "Último IP enviado:   $(cat "$IP_CACHE" 2>/dev/null || echo 'ninguno')"
        echo "DNS de ${IONOS_DOMAIN:-?}: $(getent ahostsv4 "${IONOS_DOMAIN:-invalid.}" 2>/dev/null | awk '{print $1; exit}')"
        [[ -f "$LOG" ]] && { echo "=== Últimas líneas del log ==="; tail -10 "$LOG"; }
        ;;
    "") cmd_update ;;
    *) echo "Uso: $0 [--init | --force | --dry-run | --status]"; exit 1 ;;
esac
