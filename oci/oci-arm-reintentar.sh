#!/usr/bin/env bash
# oci-arm-reintentar.sh - reintenta desde cron crear la instancia ARM gratuita de Oracle Cloud
# (VM.Standard.A1.Flex) hasta que haya capacidad, y avisa por Telegram cuando lo consigue.
#
# Envuelve oci-arm-host-capacity (https://github.com/hitrov/oci-arm-host-capacity, MIT, de Alexander Hitrov),
# que hace la llamada a la API de OCI. Este script no lo incluye: clónalo y configúralo según su README
# (su .env con los OCIDs de tu tenancy y la clave de API). Puedes tener varias cuentas, una carpeta por cuenta.
#
# Uso:   oci-arm-reintentar.sh <carpeta-de-oci-arm-host-capacity> [nombre]
# cron:  */5 * * * * /ruta/oci-arm-reintentar.sh ~/oci/cuenta1 cuenta1 #oci-arm-cuenta1
#        (el comentario #oci-arm-<nombre> es el que se borra del crontab cuando la instancia ya existe)
#
# Avisos (opcional): TELEGRAM_BOT_TOKEN y TELEGRAM_CHAT_ID en el entorno o en ~/.config/oci-arm.conf
# Con DRY_RUN=1 solo comprueba la carpeta y dice qué haría.
set -uo pipefail
DIR="${1:?uso: $0 <carpeta-de-oci-arm-host-capacity> [nombre]}"
NOMBRE="${2:-$(basename "$DIR")}"
CONF="${OCI_ARM_CONF:-$HOME/.config/oci-arm.conf}"
# shellcheck disable=SC1090
[[ -f "$CONF" ]] && source "$CONF"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/oci-arm"
LOG="$STATE/$NOMBRE.log"
OK_FLAG="$STATE/$NOMBRE.success"
mkdir -p "$STATE"

[[ -f "$OK_FLAG" ]] && exit 0                    # ya se creó: no volver a intentarlo
[[ -f "$DIR/index.php" ]] || { echo "No encuentro $DIR/index.php (¿es una copia de oci-arm-host-capacity?)" >&2; exit 1; }
if [[ "${DRY_RUN:-0}" == 1 ]]; then
  echo "[seco] ejecutaría: (cd $DIR && php index.php) -> log $LOG"
  echo "[seco] avisos Telegram: $([[ -n "${TELEGRAM_BOT_TOKEN:-}" ]] && echo activados || echo desactivados)"
  exit 0
fi

ts=$(date '+%F %T')
# La firma de las peticiones a OCI falla si el reloj va desviado: corregirlo antes de cada intento
command -v chronyc >/dev/null && chronyc makestep >/dev/null 2>&1
salida=$(cd "$DIR" && php index.php 2>&1)
echo "[$ts] $salida" >> "$LOG"

# Éxito: la API devuelve la instancia (lifecycleState en camelCase) o su OCID
if grep -qiE 'lifecycleState.*(RUNNING|PROVISIONING)|ocid1\.instance\.oc1' <<< "$salida"; then
  touch "$OK_FLAG"
  resumen=$(grep -iE 'displayName|lifecycleState' <<< "$salida" | head -3)
  echo "[$ts] ÉXITO en $NOMBRE" >> "$LOG"
  if [[ -n "${TELEGRAM_BOT_TOKEN:-}" && -n "${TELEGRAM_CHAT_ID:-}" ]]; then
    curl -s -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
      --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" \
      --data-urlencode "text=Instancia ARM de OCI creada (cuenta $NOMBRE)
$resumen" >> "$LOG" 2>&1
  fi
  # Quitar la línea de cron de esta cuenta
  (crontab -l 2>/dev/null | grep -v "#oci-arm-$NOMBRE") | crontab -
  echo "[$ts] cron de $NOMBRE desactivado" >> "$LOG"
fi
