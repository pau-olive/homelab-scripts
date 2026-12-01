#!/usr/bin/env bash
# backup-rsync.sh - copia de seguridad diaria por instantáneas con rsync. Cada ejecución crea
# <destino>/backup_<fecha> completo, pero los ficheros que no han cambiado son enlaces duros a la
# instantánea anterior (--link-dest): cada copia ocupa solo lo que cambió. Guarda las N últimas.
#
# Uso:   backup-rsync.sh <origen> <destino> [instantáneas-a-guardar]   (por defecto 14)
# cron:  30 3 * * * /ruta/backup-rsync.sh /srv/mi-proyecto /mnt/backup/mi-proyecto 14
# Exclusiones: entornos y cachés regenerables (venv, node_modules, __pycache__, logs). Añade las tuyas en
# <origen>/.backup-exclude (una por línea, sintaxis de rsync). Con DRY_RUN=1 solo muestra lo que copiaría.
set -uo pipefail
SRC="${1:?uso: $0 <origen> <destino> [n]}"; DEST_BASE="${2:?uso: $0 <origen> <destino> [n]}"; KEEP="${3:-14}"
SRC="${SRC%/}"
[[ -d "$SRC" ]] || { echo "No existe el origen $SRC" >&2; exit 1; }
mkdir -p "$DEST_BASE"
DEST_BASE=$(realpath "$DEST_BASE")   # --link-dest relativo se interpretaría desde el destino
DEST="$DEST_BASE/backup_$(date +%Y-%m-%d_%H-%M-%S)"
LOG="$DEST_BASE/backup.log"
PREV=$(find "$DEST_BASE" -maxdepth 1 -type d -name 'backup_*' | sort | tail -1)
log() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG"; }

opts=(-a --delete --exclude='venv/' --exclude='.venv/' --exclude='node_modules/' --exclude='__pycache__/'
      --exclude='*.pyc' --exclude='logs/' --exclude='hf_cache/')
[[ -f "$SRC/.backup-exclude" ]] && opts+=(--exclude-from="$SRC/.backup-exclude")
[[ -n "$PREV" ]] && opts+=(--link-dest="$PREV")
if [[ "${DRY_RUN:-0}" == 1 ]]; then
  echo "[seco] rsync ${opts[*]} $SRC/ $DEST/"
  rsync "${opts[@]}" --dry-run --itemize-changes "$SRC/" "$DEST/" | tail -20
  exit 0
fi

log "Iniciando backup $SRC -> $DEST${PREV:+ (enlaces a $(basename "$PREV"))}"
rsync "${opts[@]}" "$SRC/" "$DEST/" 2>> "$LOG"
rc=$?
if [[ $rc -eq 0 ]]; then
  log "OK: $(du -sh "$DEST" 2>/dev/null | cut -f1) (aparente; lo nuevo real es menos gracias a los enlaces)"
else
  log "ERROR: rsync terminó con código $rc"; exit $rc
fi
# Rotación: borrar las más antiguas por encima de KEEP
find "$DEST_BASE" -maxdepth 1 -type d -name 'backup_*' | sort | head -n -"$KEEP" | while read -r viejo; do
  rm -rf -- "$viejo" && log "rotación: borrada $(basename "$viejo")"
done
