# qg360-shortener

Instância dedicada e isolada do Shlink para rastreamento dos links da campanha QG360 Intelligence.

- Domínio: `vai.flavinha.net.br`
- Arquitetura e operação: [ARQUITETURA.md](ARQUITETURA.md)
- Fonte editorial dos 15 códigos: [docs/links.md](docs/links.md)

Antes do deploy, copie `.env.example` para `.env`, defina uma senha aleatória forte e, quando disponível, a licença GeoLite. Valide sem conexão com a VPS:

```powershell
Copy-Item .env.example .env
./deploy.ps1 -DryRun
```

Segredos nunca devem ser commitados.
