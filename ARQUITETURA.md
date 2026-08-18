# QG360 Encurtador — Arquitetura v0.1.0

## Decisão

O projeto usa Shlink em vez de um encurtador próprio. O prazo eleitoral favorece uma solução madura, com redirect, rastreamento, detecção de bots, API, CLI e migrações já testados. Implementar e estabilizar essas funções do zero criaria risco operacional sem vantagem proporcional para a campanha.

Versões fixadas:

- `shlinkio/shlink:5.1.4`;
- `postgres:16.14-alpine`.

As duas tags foram confirmadas nos registros oficiais em 18/08/2026. Tags móveis como `latest`, `stable` e `16-alpine` não são usadas.

## Topologia e isolamento

```text
Internet
   |
   v
Traefik existente (network_mode: host, TLS)
   |
   v
qg360-shortener / Shlink :8080
   |
   v
qg360-shortener / PostgreSQL :5432
```

- A rede bridge `qg360_shortener_net` pertence somente a este projeto.
- O volume `qg360_shortener_pgdata` e o banco `shlink` são exclusivos.
- Nenhuma porta é publicada no host.
- A rede externa `proxy` não é declarada nem utilizada.
- Não existe dependência de banco, volume ou container de outro projeto.
- O volume `qg360_shortener_geolite`, montado em `/etc/shlink/data`, persiste o banco GeoLite entre reinícios.

O Traefik usa `Referrer-Policy: no-referrer-when-downgrade` neste serviço. A diferença em relação ao linktree (`strict-origin-when-cross-origin`) é intencional: o Shlink precisa receber o referrer disponível para atribuir a origem do clique. Como os redirects saem de HTTPS, o navegador não envia referrer em downgrade para HTTP, mas pode enviá-lo para destinos HTTPS.

## Redirect e cache

`REDIRECT_STATUS_CODE=302` é explícito. Redirect permanente (`301`) poderia ficar armazenado no navegador e impedir a contagem de cliques repetidos. `REDIRECT_CACHE_LIFETIME=0` também fica explícito; na versão 5.1.4, porém, essa variável somente altera o cache de redirects `301` ou `308`, portanto não tem efeito sobre o `302` configurado.

## Disponibilidade

O redirect depende do banco. Se o PostgreSQL ficar indisponível, os links deixam de funcionar. As mitigações desta versão são:

- `restart: unless-stopped` nos dois serviços;
- healthcheck do PostgreSQL antes da inicialização do Shlink;
- healthcheck público do Shlink em `/rest/health`;
- carga esperada baixa;
- backup lógico com retenção;
- monitoramento externo a ser configurado após o deploy.

O healthcheck reduz o tempo de detecção, mas não elimina a dependência síncrona do banco.

## Contrato para o QG360 LinkConnector

### Autenticação

O método confirmado para a REST API do Shlink é o header:

```http
X-Api-Key: <chave>
Accept: application/json
```

Não usar Bearer. A chave deve ser criada uma única vez na VPS, depois que o serviço estiver saudável:

```bash
docker compose exec shlink shlink api-key:generate --name="qg360-connector"
```

O Shlink armazena hash da chave e mostra o valor somente na criação. A chave deve ficar no `.env` local do QG360, nunca neste repositório. `INITIAL_API_KEY` é deliberadamente ausente do compose para não expor credencial em `docker inspect`.

### Endpoint de visitas por código

Usar a versão mais recente suportada pela instância 5.1.4:

```http
GET https://vai.flavinha.net.br/rest/v3/short-urls/{shortCode}/visits
    ?domain=vai.flavinha.net.br
    &startDate=<ISO-8601>
    &endDate=<ISO-8601>
    &excludeBots=true
    &page=1
    &itemsPerPage=100
```

`domain`, `startDate` e `endDate` são opcionais. O conector deve sempre enviar `excludeBots=true`. Previews automáticos do WhatsApp, Instagram e outras plataformas podem multiplicar artificialmente os totais.

Formato resumido da resposta:

```json
{
  "visits": {
    "data": [
      {
        "referer": "https://origem.example/",
        "date": "2026-08-18T10:00:00-04:00",
        "userAgent": "...",
        "visitLocation": null,
        "potentialBot": false,
        "visitedUrl": "https://vai.flavinha.net.br/grupo",
        "redirectUrl": "https://chat.whatsapp.com/..."
      }
    ],
    "pagination": {
      "currentPage": 1,
      "pagesCount": 1,
      "itemsPerPage": 100,
      "itemsInCurrentPage": 1,
      "totalItems": 1
    }
  }
}
```

Todos os endpoints que retornam visitas incluem `potentialBot`. O filtro `excludeBots` é suportado no servidor, mas o conector ainda deve tratar `potentialBot=true` defensivamente caso consuma uma resposta obtida sem o filtro.

### Paginação e limites

Na API 5.1.4, `page` começa em 1. Se `itemsPerPage` for omitido, o endpoint de visitas retorna todos os itens; a especificação não declara um teto máximo. Para evitar respostas sem limite, o contrato do QG360 fixa lotes de 100 e avança até `currentPage >= pagesCount`. Datas são ISO-8601 e o Shlink as converte para `America/Cuiaba` antes da consulta.

## CLI e idempotência editorial

O prompt original cita `--tags`, mas o Shlink 5 removeu essa opção. A CLI 5.1.4 usa `--tag` repetível. Também usa `short-url:resolve`, não o antigo `short-url:parse`. `scripts/create-links.sh` aplica a sintaxe da versão fixada e funciona como reconciliação:

- cria o código com `short-url:create --custom-slug --tag` quando ausente;
- atualiza destino, tag e título com `short-url:edit` quando presente.

Assim, uma segunda execução não duplica nem falha e também corrige drift em relação a `docs/links.md`.

## Privacidade e LGPD

- `ANONYMIZE_REMOTE_ADDR=true` mantém o IP anonimizado antes de persistir.
- A localização derivada do GeoLite é usada no máximo até cidade.
- Sem `GEOLITE_LICENSE_KEY`, o serviço sobe, mas a geolocalização fica completamente desabilitada.
- O sistema não deve formar perfil nem tentar identificar um eleitor individualmente.
- Referrer, user-agent e localização devem ser usados somente de forma agregada para mensuração de campanha.

## Imutabilidade

Código publicado em material impresso nunca é apagado e nunca fica sem destino. Se o destino deixar de existir, ele é substituído por outro destino válido. O código `santinho` é permanente e seu rótulo obrigatório é **“Entradas pelo endereço antigo”**, pois o tráfego pode vir de QR, digitação, favoritos ou links antigos.

## Operação segura

- Preparar o segredo local com `Copy-Item .env.example .env`, substituir o placeholder por senha aleatória de pelo menos 24 caracteres e preencher a licença GeoLite quando disponível.
- Validar sem conexão remota com `./deploy.ps1 -DryRun`; publicar somente depois com `./deploy.ps1`.
- Executar `docker compose down` somente dentro de `~/qg360-shortener` e apenas quando houver decisão operacional explícita.
- Nunca executar comandos `docker system prune`, `docker volume prune` ou equivalentes.
- Nunca conectar este projeto à rede `proxy`.
- Antes de cada comando Docker na VPS, imprimir e conferir `pwd`.
- Usar `./scripts/backup.sh` para gerar `pg_dump`; arquivos com mais de sete dias são removidos automaticamente.
- O deploy mostra apenas `docker compose ps` deste projeto. A verificação global de não interferência é uma etapa manual e somente de leitura.

## Referências verificadas

- Variáveis de ambiente: <https://shlink.io/documentation/environment-variables/>
- Autenticação: <https://shlink.io/documentation/api-docs/authentication/>
- API: <https://api-spec.shlink.io/>
- Bot detection e healthcheck: <https://shlink.io/documentation/some-features/>
- Instalação Docker/CLI: <https://shlink.io/documentation/install-docker-image/>
- Tag Shlink: <https://hub.docker.com/r/shlinkio/shlink/tags>
- Tag PostgreSQL: <https://hub.docker.com/_/postgres/tags>
