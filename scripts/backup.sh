#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PROJECT_ROOT=$(dirname -- "$SCRIPT_DIR")
BACKUP_DIR="$PROJECT_ROOT/backups"
TIMESTAMP=$(date -u +%Y%m%dT%H%M%SZ)
BACKUP_FILE="$BACKUP_DIR/qg360-shortener-$TIMESTAMP.dump"

mkdir -p -- "$BACKUP_DIR"
cd "$PROJECT_ROOT"

# Regra de segurança: sempre confirmar o diretório antes de qualquer Docker na VPS.
pwd
docker compose exec -T db pg_dump \
    --username=shlink \
    --dbname=shlink \
    --format=custom \
    --no-owner \
    --no-acl > "$BACKUP_FILE"

if [ ! -s "$BACKUP_FILE" ]; then
    rm -f -- "$BACKUP_FILE"
    echo 'Backup vazio; arquivo removido.' >&2
    exit 1
fi

# Retencao exata de sete dias (10.080 minutos), somente no diretorio fixo do projeto.
find "$BACKUP_DIR" -maxdepth 1 -type f -name 'qg360-shortener-*.dump' -mmin +10080 -delete

printf 'Backup criado: %s\n' "$BACKUP_FILE"
