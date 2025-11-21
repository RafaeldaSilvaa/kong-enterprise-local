Kong Enterprise Local (Exemplo) - README
=========================================

Visão geral
----------
Este repositório fornece uma pilha local baseada em Docker Compose para experimentar o Kong (OSS), Postgres, Redis, backends de teste (httpbin), e um conjunto de observabilidade (Prometheus, Grafana, Jaeger, Node Exporter). O objetivo é facilitar um ambiente reproduzível para desenvolvimento e demonstração de fluxos comuns: migrações do Kong, configuração via Admin API (script `init.sh`), e um fluxo OAuth2 para consumo de APIs protegidas.

O que está incluído
-------------------
- Postgres (armazenamento de dados do Kong)
- Redis (opcional; usado como backend de rate-limiting ou cache conforme plugins)
- Duas instâncias Kong (proxies) + container de migrations
- Dois backends de teste (`backend-a`, `backend-b`) usando httpbin
- Observabilidade: Prometheus, Grafana, Jaeger, Node Exporter
- `kong-init` (container baseado em Alpine) que roda `init.sh` para criar upstreams, serviços, rotas, plugins, consumidores e credenciais OAuth2
- Scripts auxiliares em `scripts/`, incluindo `get-token.sh`
- Certificado SSL auto-assinado em `certs/` (localhost) para suportar requisições HTTPS

Pré-requisitos
--------------
- Docker Desktop (com Compose V2 integrado) no Windows
- Pelo menos 8GB de RAM livre para rodar a stack inteira
- Network/Firewall permitindo portas locais necessárias

Rápido resumo de portas
----------------------
- Kong (proxy): 8000 (HTTP), 8443 (HTTPS)
- Kong (admin): 8001 (HTTP)
- Kong (proxy secundário): 8002, 8444, admin 8003 (apenas para simulação)
- Postgres: 5432 (interno)
- Redis: 6379
- httpbin backends: 18081, 18082
- Prometheus: 9090
- Grafana: 3000
- Jaeger UI: 16686

Instruções rápidas (Quickstart)
------------------------------
1) Clonar o repositório e entrar na pasta do projeto
   - Já está no workspace se você está seguindo este README.

2) Validar o `docker-compose.yml`
   - No PowerShell, execute:

```powershell
docker compose -f "./docker-compose.yml" config --quiet
```

Se o comando não retornar erro, o compose está válido.

3) Subir a stack (modo detached)

```powershell
docker compose -f "./docker-compose.yml" up -d --build
```

Observações:
- O serviço `kong-migrations` aguarda o Postgres via TCP e executa `kong migrations bootstrap`.
- `kong-init` é um container que roda `init.sh` apenas uma vez (restart: 'no'). Ele aplica configurações via Admin API.

4) Conferir logs do `kong-init` para ver os recursos criados

```powershell
docker logs -f kong_init
```

Validação do fluxo OAuth2 (exemplo rápido)
-----------------------------------------
Existe um helper `scripts/get-token.sh` que facilita o fluxo e evita problemas de quoting no PowerShell. Recomendo executá-lo dentro de um container conectado à mesma rede do compose (ou usar o próprio `kong_init` se necessário).

Exemplo usando um container temporário (Alpine) que compartilha a rede do compose:

```powershell
# executa um container temporário na mesma rede e roda o script get-token.sh
docker compose run --rm --service-ports kong-init /bin/sh -c "apk add --no-cache curl jq >/dev/null 2>&1 || true; /scripts/get-token.sh"
```

O script faz:
- Requisita um token OAuth2 para o cliente credenciado criado por `init.sh` (Basic Auth + grant_type=client_credentials)
- Faz uma chamada GET para `http://kong:8000/api/v1/get` com o token e exibe o retorno do httpbin

Se tudo funcionar, você verá um JSON do httpbin contendo cabeçalhos injetados pelo Kong (ex.: X-Consumer-Username).

Usando Insomnia no Windows (requisições locais)
-----------------------------------------------
O Kong está configurado com um certificado SSL auto-assinado (gerado em `certs/kong.crt` e `certs/kong.key`). Para fazer requisições do Insomnia na sua máquina local, siga estes passos:

**1) Adicionar certificado ao Insomnia (uma única vez)**

- No Insomnia, vá para `Preferences` → `General` → `Certificates (TLS)`
- Clique em `Add Certificate`
- Para `Host`: coloque `localhost` (ou `127.0.0.1`)
- Para `Client Certificate`: selecione o arquivo `certs/kong.crt` do seu repositório
- Para `Client Key`: selecione o arquivo `certs/kong.key` do seu repositório
- Salve e feche o diálogo

**2) Desabilitar SSL Certificate Verification (se necessário)**

- Vá para `Preferences` → `Network` → `SSL Verification`
- Desabilite se receber aviso de certificado inválido (pois é auto-assinado)
- Alternativamente, importe o certificado como uma autoridade certificadora (CA) confiável no seu sistema

**3) Fazer requisições no Insomnia**

Agora você pode fazer requisições para `https://localhost:8443` ou `http://localhost:8000` diretamente:

**Exemplo 1: Obter token OAuth2**
```
POST https://localhost:8443/oauth2/token

Auth: Basic Auth
  Username: mobile-partner-client-id
  Password: mobile-partner-secret

Body (form-urlencoded):
  grant_type=client_credentials

Response esperado:
  {
    "access_token": "eyJ...",
    "token_type": "bearer",
    "expires_in": 3600
  }
```

**Exemplo 2: Chamar API protegida com token**
```
GET http://localhost:8000/api/v1/get

Headers:
  Authorization: Bearer <TOKEN_RECEBIDO_ACIMA>
  X-Correlation-Id: insomnia-test

Response esperado:
  JSON do httpbin incluindo cabeçalhos: X-Consumer-Username, X-Credential-Identifier, etc.
```

Exemplo manual (curl dentro do container)
----------------------------------------
Dentro de um container Alpine na mesma rede (ou no próprio `kong_init`), você pode fazer:

```bash
# obter token
TOKEN=$(curl -ks -u mobile-partner-client-id:mobile-partner-client-secret \
  -d "grant_type=client_credentials" \
  https://kong:8443/oauth2/token | jq -r .access_token)

# chamar API protegida
curl -ks -H "Authorization: Bearer $TOKEN" http://kong:8000/api/v1/get | jq
```

Aviso sobre PowerShell e curl
----------------------------
No Windows PowerShell, `curl` pode mapear para `Invoke-WebRequest` e causar problemas de flags. Use `curl.exe` (o binário do cliente curl) ou execute os comandos dentro de um container (como mostrado acima) para evitar problemas de quoting.

Certificado SSL (Auto-assinado)
-------------------------------
O Kong está configurado com um certificado SSL auto-assinado para localhost. O certificado está armazenado em:
- Chave privada: `certs/kong.key`
- Certificado público: `certs/kong.crt`

Estes arquivos são montados no Kong durante a inicialização via Docker Compose. O certificado é válido por 365 dias a partir da data de geração.

**Para requisições com curl localmente (fora de um container):**
Use o flag `-k` (ou `--insecure`) para aceitar o certificado auto-assinado:

```powershell
curl.exe -k https://localhost:8443/admin/status
```

Arquitetura e contrato do `init.sh`
-----------------------------------
O `init.sh` usado pelo `kong-init` faz configurações idempotentes via Admin API:
- Cria upstream `fintech-upstream` e targets `backend-a:80` e `backend-b:80` (com tratamento para targets já existentes)
- Cria serviço `fintech-service` e rota `fintech-route` (aplica patch para `strip_path=true` se necessário)
- Habilita plugins globais e por-service (Prometheus, Zipkin/Tracing, CORS, ACL, OAuth2)
- Registra consumidor `app-mobile-parceiro` com ACL `premium` e cria credencial OAuth2 (com fallback quando necessário)

O script é escrito para ser re-executável: ele verifica existência antes de criar, aplica patches onde preciso e ignora erros tipo unique-constraint em targets.

Pinagem de imagens e compatibilidade
-----------------------------------
- Para maior previsibilidade, as imagens de runtime foram pinadas para versões estáveis (por exemplo, `kong:3.9.1`, `prom/prometheus:v2.50.0`, `grafana/grafana:9.5.5`, `prom/node-exporter:v1.6.1`).
- Plugins e payloads no `init.sh` devem ser compatíveis com a versão do Kong usada; caso você troque a versão, revise as definições de plugin (campos e estruturas) — algumas chaves mudam entre versões.

Troubleshooting (problemas comuns)
---------------------------------
1) Erro "pg_isready: not found" ou "nc: not found" durante waits
   - Algumas imagens não trazem utilitários; a solução aqui foi usar um loop bash com `/dev/tcp` para aguardar o Postgres.

2) `docker compose config` reclama de `version` obsoleto
   - Compose V2 recomenda remover o campo `version`. Se preferir manter, não afeta a execução, mas a ferramenta exibe um warning.

3) Erros de schema ao criar plugins (schema violation)
   - Significa que a payload enviada não respeita o schema da versão do Kong em execução. Ajuste `init.sh` removendo campos não suportados ou atualize o payload conforme o schema retornado pelo Admin API.

4) "Could not resolve host: kong" quando faz requisições do host
   - Alguns comandos precisam rodar dentro da rede do compose para resolver o hostname `kong` (o host local não conhece esse nome). Rode os comandos com `docker compose run --rm ...` ou use `localhost:8000`/`127.0.0.1:8000` dependendo da situação.

5) PowerShell quoting/`curl` alias
   - Use `curl.exe` ou rode as requisições dentro de um container para evitar problemas com o alias `curl` do PowerShell.

Sugestões de melhorias futuras
-----------------------------
- Transformar `init.sh` em um pequeno utilitário Go/Python para melhores logs, retry/backoff e testes automáticos.
- Adicionar checks automáticos (smoke tests) que validem o Admin API e token flow após o `kong-init` terminar.
- Separar stack observability em um profile docker-compose (`docker compose --profile observability up`) para reduzir footprint durante desenvolvimento.

Contribuindo
------------
Sinta-se à vontade para abrir PRs com melhorias nas configurações, nos scripts e na documentação. Ao submeter mudanças que envolvem plugins do Kong, inclua uma nota sobre qual versão do Kong foi validada.

Licença
-------
Este repositório é um exemplo/demonstração. Reutilize conforme necessário.
# Kong OSS — Enterprise-grade Local Demo (Fintech-focused)

This repo contains a production-minded local sandbox for Kong OSS with full automation.

## What's new in this "complete" package
- `init.sh` now creates explicit OAuth2 credentials (client_id/client_secret) so examples work out-of-the-box
- `examples/requests.sh` script uses jq to request token and call the API, plus trigger rate-limiting
- Grafana provisioning + a simple dashboard
- Comprehensive README and architecture docs

## Quickstart

1. Ensure you have Docker and docker-compose (v2+)
2. Make init executable: `chmod +x init.sh && chmod +x scripts/wait-for-it.sh && chmod +x examples/requests.sh`
3. Start the stack: `docker compose up -d`
4. Tail init logs to get confirmation: `docker compose logs -f kong_init`

## Examples
After setup, run:

```bash
./examples/requests.sh
```

This will:
- Request an OAuth2 token
- Call the protected endpoint
- Fire multiple requests to show rate-limiting behavior

## Kubernetes migration
See `infra-docs/architecture.md` for a professional migration plan to Kubernetes, including Helm and GitOps recommendations.
