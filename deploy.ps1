[CmdletBinding()]
param(
    [string]$Server = '2.25.143.123',
    [string]$SshUser = 'luke2',
    [string]$RemoteDirectory = 'qg360-shortener',
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$domain = 'vai.flavinha.net.br'

function Write-Step {
    param([string]$Message)
    Write-Host "`n==> $Message" -ForegroundColor Cyan
}

function Assert-LastExitCode {
    param([string]$Action)
    if ($LASTEXITCODE -ne 0) {
        throw "$Action falhou com o código $LASTEXITCODE."
    }
}

function ConvertTo-BashSingleQuotedValue {
    param([string]$Value)
    if ($Value.Contains("'")) {
        throw 'Os parâmetros de deploy não podem conter aspas simples.'
    }
    return "'$Value'"
}

function Get-DotEnvValue {
    param(
        [string]$Path,
        [string]$Name
    )

    $prefix = "$Name="
    $line = Get-Content -LiteralPath $Path |
        Where-Object { $_.TrimStart().StartsWith($prefix, [StringComparison]::Ordinal) } |
        Select-Object -Last 1

    if ($null -eq $line) {
        return $null
    }

    $trimmedLine = $line.Trim()
    $value = $trimmedLine.Substring($prefix.Length).Trim()
    if ($value.Length -ge 2 -and $value[0] -eq '"' -and $value[$value.Length - 1] -eq '"') {
        return $value.Substring(1, $value.Length - 2)
    }
    return $value
}

foreach ($parameter in @($Server, $SshUser, $RemoteDirectory)) {
    if ($parameter.Contains("'")) {
        throw 'Os parâmetros de deploy não podem conter aspas simples.'
    }
}
if ($Server -notmatch '^[A-Za-z0-9.-]+$') {
    throw 'Server contém caracteres não permitidos.'
}
if ($SshUser -notmatch '^[A-Za-z0-9._-]+$') {
    throw 'SshUser contém caracteres não permitidos.'
}
if ($RemoteDirectory -notmatch '^[A-Za-z0-9._-]+$') {
    throw 'RemoteDirectory deve ser um nome simples, sem barras ou espaços.'
}

$projectRoot = $PSScriptRoot
$envPath = Join-Path $projectRoot '.env'
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$archiveName = "qg360-shortener-deploy-$timestamp.tgz"
$archivePath = Join-Path ([System.IO.Path]::GetTempPath()) $archiveName
$target = "${SshUser}@${Server}"

$requiredFiles = @(
    'ARQUITETURA.md',
    'CHANGELOG.md',
    'docker-compose.yml',
    '.env',
    '.env.example',
    '.gitignore',
    '.gitattributes',
    'deploy.ps1',
    'scripts/create-links.sh',
    'scripts/backup.sh',
    'docs/links.md'
)

Write-Step 'Validando arquivos e segredos locais'
foreach ($requiredFile in $requiredFiles) {
    $requiredPath = Join-Path $projectRoot $requiredFile
    if (-not (Test-Path -LiteralPath $requiredPath -PathType Leaf)) {
        throw "Arquivo obrigatório ausente: $requiredFile"
    }
}

$dbPassword = Get-DotEnvValue -Path $envPath -Name 'DB_PASSWORD'
if ([string]::IsNullOrWhiteSpace($dbPassword) -or
    $dbPassword -match 'CHANGE_ME|REPLACE|EXAMPLE' -or
    $dbPassword.Length -lt 24) {
    throw 'DB_PASSWORD deve ter ao menos 24 caracteres e não pode ser um placeholder.'
}

$expectedEnvironment = [ordered]@{
    DEFAULT_DOMAIN   = 'vai.flavinha.net.br'
    IS_HTTPS_ENABLED = 'true'
    DB_DRIVER        = 'postgres'
    DB_HOST          = 'db'
    DB_NAME          = 'shlink'
    DB_USER          = 'shlink'
    TIMEZONE         = 'America/Cuiaba'
}
foreach ($entry in $expectedEnvironment.GetEnumerator()) {
    $actualValue = Get-DotEnvValue -Path $envPath -Name $entry.Key
    if ($actualValue -cne $entry.Value) {
        throw "Valor inválido em .env: $($entry.Key) deve ser '$($entry.Value)'."
    }
}

$geoLiteKey = Get-DotEnvValue -Path $envPath -Name 'GEOLITE_LICENSE_KEY'
if ([string]::IsNullOrWhiteSpace($geoLiteKey)) {
    Write-Warning 'GEOLITE_LICENSE_KEY ausente: o serviço sobe, mas não geolocaliza visitas.'
}

if (Select-String -LiteralPath (Join-Path $projectRoot 'docker-compose.yml') -Pattern 'INITIAL_API_KEY' -Quiet) {
    throw 'INITIAL_API_KEY é proibida no docker-compose.yml.'
}

if (-not (Get-Command 'tar.exe' -ErrorAction SilentlyContinue)) {
    throw 'Comando obrigatório não encontrado: tar.exe'
}
if (-not $DryRun) {
    foreach ($command in @('scp.exe', 'ssh.exe')) {
        if (-not (Get-Command $command -ErrorAction SilentlyContinue)) {
            throw "Comando obrigatório não encontrado: $command"
        }
    }
}

Write-Step "Verificando DNS de $domain"
$dnsRecords = Resolve-DnsName -Name $domain -Type A -ErrorAction Stop |
    Where-Object { $_.Type -eq 'A' -and -not [string]::IsNullOrWhiteSpace($_.IPAddress) }
if (@($dnsRecords).Count -eq 0) {
    throw "$domain não possui registro A resolvido."
}
Write-Host ("DNS: {0}" -f (($dnsRecords | Select-Object -ExpandProperty IPAddress) -join ', ')) -ForegroundColor DarkGray

try {
    Write-Step 'Criando o pacote de publicação'
    $tarArguments = @(
        '-czf', $archivePath,
        '-C', $projectRoot,
        'ARQUITETURA.md',
        'CHANGELOG.md',
        'docker-compose.yml',
        '.env',
        '.env.example',
        '.gitignore',
        '.gitattributes',
        'deploy.ps1',
        'scripts',
        'docs'
    )
    & tar.exe @tarArguments
    Assert-LastExitCode 'A criação do pacote'

    $archive = Get-Item -LiteralPath $archivePath
    Write-Host ("Pacote criado: {0:N1} KB" -f ($archive.Length / 1KB)) -ForegroundColor DarkGray

    if ($DryRun) {
        Write-Host 'Dry-run concluído. DNS, arquivos, segredo e pacote foram validados; nenhuma conexão com a VPS foi realizada.' -ForegroundColor Green
        return
    }

    $sshOptions = @(
        '-o', 'StrictHostKeyChecking=accept-new',
        '-o', 'ServerAliveInterval=30',
        '-o', 'ServerAliveCountMax=4'
    )

    Write-Step "Enviando o pacote para $target"
    Write-Host 'O SCP poderá solicitar a senha SSH.' -ForegroundColor Yellow
    & scp.exe @sshOptions $archivePath "${target}:~/$archiveName"
    Assert-LastExitCode 'O envio do pacote'

    $quotedArchiveName = ConvertTo-BashSingleQuotedValue $archiveName
    $quotedRemoteDirectory = ConvertTo-BashSingleQuotedValue $RemoteDirectory

    $remoteScript = @'
set -eu

archive_name=__ARCHIVE_NAME__
remote_directory=__REMOTE_DIRECTORY__
archive_path="$HOME/$archive_name"
project_path="$HOME/$remote_directory"
backup_path="$HOME/$remote_directory.backup.$(date +%Y%m%d-%H%M%S)"
staging_path=''

cleanup() {
    rm -f -- "$archive_path"
    if [ -n "$staging_path" ] && [ -d "$staging_path" ]; then
        rm -rf -- "$staging_path"
    fi
}
trap cleanup EXIT HUP INT TERM

compose() {
    pwd >&2
    docker compose "$@"
}

if [ ! -f "$archive_path" ]; then
    echo "Pacote remoto não encontrado: $archive_path" >&2
    exit 1
fi
if [ -L "$project_path" ]; then
    echo "Diretório remoto não pode ser um link simbólico: $project_path" >&2
    exit 1
fi

staging_path=$(mktemp -d "$HOME/$remote_directory.deploy.XXXXXX")
tar -xzf "$archive_path" -C "$staging_path"

cd "$staging_path"
compose config -q

cd "$HOME"
if [ -d "$project_path" ]; then
    echo "Criando backup recuperável em: $backup_path"
    mv -- "$project_path" "$backup_path"
fi
mv -- "$staging_path" "$project_path"
staging_path=''

cd "$project_path"
chmod 0600 .env
chmod 0755 scripts/create-links.sh scripts/backup.sh
compose up -d

echo 'Aguardando healthcheck do Shlink...'
healthy=0
attempt=1
while [ "$attempt" -le 60 ]; do
    status=$(compose ps --format json shlink 2>/dev/null || true)
    if printf '%s' "$status" | grep -Eq '"Health"[[:space:]]*:[[:space:]]*"healthy"'; then
        healthy=1
        break
    fi
    sleep 2
    attempt=$((attempt + 1))
done
if [ "$healthy" -ne 1 ]; then
    compose ps
    echo 'Shlink não ficou healthy em 120 segundos.' >&2
    exit 1
fi

./scripts/create-links.sh

echo 'Aguardando publicação HTTPS pelo Traefik...'
public_healthy=0
attempt=1
while [ "$attempt" -le 30 ]; do
    if health_payload=$(curl -fsS 'https://vai.flavinha.net.br/rest/health' 2>/dev/null); then
        public_healthy=1
        break
    fi
    sleep 2
    attempt=$((attempt + 1))
done
if [ "$public_healthy" -ne 1 ]; then
    echo 'Health público não respondeu em 60 segundos.' >&2
    exit 1
fi
printf 'Health público: %s\n' "$health_payload"

grupo_status=$(curl -sS -I -o /dev/null -w '%{http_code}' 'https://vai.flavinha.net.br/grupo')
santinho_status=$(curl -sS -I -o /dev/null -w '%{http_code}' 'https://vai.flavinha.net.br/santinho')
if [ "$grupo_status" != '302' ] || [ "$santinho_status" != '302' ]; then
    echo "Redirect inesperado: grupo=$grupo_status santinho=$santinho_status" >&2
    exit 1
fi
printf 'Redirect 302 confirmado: grupo=%s santinho=%s\n' "$grupo_status" "$santinho_status"

compose exec -T shlink shlink short-url:list
compose ps

echo 'DEPLOY_OK'
echo 'URL=https://vai.flavinha.net.br/'
echo 'API_KEY_PENDENTE=docker compose exec shlink shlink api-key:generate --name="qg360-connector"'
if [ -d "$backup_path" ]; then
    echo "BACKUP=$backup_path"
fi
'@
    $remoteScript = $remoteScript.Replace('__ARCHIVE_NAME__', $quotedArchiveName)
    $remoteScript = $remoteScript.Replace('__REMOTE_DIRECTORY__', $quotedRemoteDirectory)
    $encodedRemoteScript = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($remoteScript))

    Write-Step 'Publicando a instância isolada na VPS'
    Write-Host 'O SSH poderá solicitar a senha novamente.' -ForegroundColor Yellow
    & ssh.exe @sshOptions $target "printf '%s' '$encodedRemoteScript' | base64 -d | sh"
    Assert-LastExitCode 'O deploy remoto'

    Write-Host "`nDeploy concluído: https://$domain/" -ForegroundColor Green
}
finally {
    if (Test-Path -LiteralPath $archivePath) {
        Remove-Item -LiteralPath $archivePath -Force
    }
}
