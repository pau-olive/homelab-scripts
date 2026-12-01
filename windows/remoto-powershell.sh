#!/usr/bin/env bash
# remoto-powershell.sh - ejecuta un script de PowerShell en un Windows remoto por SSH (OpenSSH Server de Windows),
# sin copiar ficheros ni pelearse con las comillas: el script se lee de la entrada estándar y viaja como
# -EncodedCommand (UTF-16LE en base64), que PowerShell decodifica tal cual.
#
# Uso:   remoto-powershell.sh usuario@equipo [opciones de ssh...] < script.ps1
#        echo 'Get-Volume | ft' | remoto-powershell.sh admin@pc-salon -i ~/.ssh/id_ed25519
# Con DRY_RUN=1 muestra el comando sin conectarse.
set -euo pipefail
DESTINO="${1:?uso: $0 usuario@equipo [opciones de ssh] < script.ps1}"; shift
B64=$(python3 -c 'import sys, base64; print(base64.b64encode(sys.stdin.buffer.read().decode("utf-8").encode("utf-16-le")).decode())')
if [[ "${DRY_RUN:-0}" == 1 ]]; then
  echo "[seco] ssh $* $DESTINO powershell -NoProfile -EncodedCommand <${#B64} caracteres>"
  echo "[seco] script decodificado:"; python3 -c 'import sys, base64; print(base64.b64decode(sys.argv[1]).decode("utf-16-le"))' "$B64"
  exit 0
fi
ssh -o ConnectTimeout=20 "$@" "$DESTINO" powershell -NoProfile -EncodedCommand "$B64" 2>&1 | tr -d '\r'
