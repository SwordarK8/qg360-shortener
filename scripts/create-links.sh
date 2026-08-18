#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PROJECT_ROOT=$(dirname -- "$SCRIPT_DIR")
cd "$PROJECT_ROOT"

# Regra de segurança: sempre confirmar o diretório antes de qualquer Docker na VPS.
pwd
docker compose exec -T shlink sh -s <<'SHLINK_SCRIPT'
set -eu

domain=${DEFAULT_DOMAIN:-vai.flavinha.net.br}

upsert_link() {
    slug=$1
    destination=$2
    tag=$3
    title=$4

    if shlink short-url:resolve "$slug" --domain="$domain" >/dev/null 2>&1; then
        shlink short-url:edit "$slug" \
            --domain="$domain" \
            --long-url="$destination" \
            --tag="$tag" \
            --title="$title" >/dev/null
        printf 'atualizado  /%s -> %s\n' "$slug" "$destination"
    else
        shlink short-url:create "$destination" \
            --domain="$domain" \
            --custom-slug="$slug" \
            --tag="$tag" \
            --title="$title" >/dev/null
        printf 'criado      /%s -> %s\n' "$slug" "$destination"
    fi
}

# Shlink 5.x removeu --tags. --tag e repetível e e a opcao suportada.
upsert_link ig 'https://links.flavinha.net.br/' bio 'Bio - Instagram'
upsert_link fb 'https://links.flavinha.net.br/' bio 'Bio - Facebook'
upsert_link tt 'https://links.flavinha.net.br/' bio 'Bio - TikTok'
upsert_link yt 'https://links.flavinha.net.br/' bio 'Bio - YouTube'

upsert_link foto 'https://minhafotocom.flavinha.net.br/' botao 'Minha foto com a Flavinha'
upsert_link figurinhas 'https://whatsapp.com/channel/0029Vb96dmiJP20ybKAphz1u' botao 'Figurinhas'
upsert_link zap 'https://wa.me/5566999976366' botao 'WhatsApp'
upsert_link grupo 'https://chat.whatsapp.com/JtNzFrwmf1g0HD8Odl9aNA?s=cl&p=a&mlu=1&amv=3' botao 'Grupo de mobilização'
upsert_link insta 'https://www.instagram.com/flavinha.mt/' botao 'Instagram'
upsert_link face 'https://www.facebook.com/flavinhapormt' botao 'Facebook'
upsert_link tiktok 'https://www.tiktok.com/@flavinha.mt' botao 'TikTok'
upsert_link tube 'https://www.youtube.com/@flavinha.rodrigues' botao 'YouTube'
upsert_link site 'https://flavinha.net.br/' botao 'Site oficial'
upsert_link entregas 'https://matogrossoja.flavinha.net.br/entregas.html' botao 'Entregas'

# Permanente: impresso em QR. Nunca apagar nem remover o destino.
upsert_link santinho 'https://links.flavinha.net.br/' impresso 'Entradas pelo endereço antigo'

printf 'Concluido: 15 codigos reconciliados.\n'
SHLINK_SCRIPT
