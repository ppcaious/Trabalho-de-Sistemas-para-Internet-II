# Deploy: Render (aplicação) + Neon (PostgreSQL)

Arquitetura publicada (nenhuma credencial vai para o repositório):

```
navegador ──► Render Static Site (frontend, HTML/CSS/JS)
                 │  rewrite  /api/*
                 ▼
              Render Web Service (backend Flask + Gunicorn, Dockerfile)
                 │  DATABASE_URL (variável de ambiente)
                 ▼
              Neon (PostgreSQL 16+, conexão direta, SSL)
```

## 1. Banco de dados no Neon

1. Em <https://neon.com>, criar conta e um projeto (ex.: `servidores`). Escolher a
   **mesma região** que será usada no Render (ex.: AWS US East).
2. Em **Connect**, desligar **Connection pooling** e copiar a string de conexão
   **direta** (hostname **sem** `-pooler`). O backend define `statement_timeout`
   ao conectar, e o pooler do Neon rejeita esse parâmetro.
3. Criar as tabelas e importar os dados a partir do computador, sem gravar a
   credencial em arquivo:

   ```bash
   cd projeto
   read -rs -p "String de conexão do Neon: " DATABASE_URL; export DATABASE_URL; echo
   docker run --rm -e DATABASE_URL -v "$PWD/db":/db -w /db postgres:16-alpine \
       bash scripts/carregar_neon.sh
   ```

   (Com `psql` instalado, basta `bash db/scripts/carregar_neon.sh`.)
   O script cria o schema (`01_schema.sql`), importa `db/data/*` (~1,5 milhão de
   registros) e cria os índices (`30_indices.sql`). Leva alguns minutos.
4. Conferir no **SQL Editor** do Neon:

   ```sql
   SELECT situacao, count(*) FROM servidores GROUP BY 1;
   -- ATIVO 1092160 · APOSENTADO 412354
   ```

Plano gratuito do Neon: 1 GB por projeto. A base completa ocupa ~0,5 GB; durante a
importação chega a ~0,65 GB (tabelas temporárias, removidas no fim).

### Plano B: carregar só uma parte dos registros
Se a importação falhar por tamanho, carregar 1 de cada 3 linhas:

```bash
mkdir -p /tmp/reduzido
awk 'NR<=2 || NR%3==0' db/data/CARREIRA_082026.txt > /tmp/reduzido/CARREIRA_082026.txt
awk 'NR==1 || NR%3==0' db/data/APOSENTADOS_052026_FULL.csv > /tmp/reduzido/APOSENTADOS_052026_FULL.csv
docker run --rm -e DATABASE_URL -e DADOS_DIR=/reduzido -v /tmp/reduzido:/reduzido \
    -v "$PWD/db":/db -w /db postgres:16-alpine bash scripts/carregar_neon.sh
```
(Se o banco ficou pela metade, apagar antes: `DROP TABLE servidores, cargos, orgaos, ufs CASCADE;`.)

## 2. Backend no Render (Web Service)

1. <https://render.com> → **New + → Web Service** → conectar o repositório do GitHub.
2. Configurar:

   | Campo | Valor |
   |---|---|
   | Language | Docker |
   | Root Directory | `projeto/backend` |
   | Dockerfile Path | `./Dockerfile` |
   | Region | a mesma do Neon |
   | Instance Type | Free |
   | Health Check Path | `/` (leve, não consulta o banco) |

3. Em **Environment Variables**:

   | Variável | Valor | Por quê |
   |---|---|---|
   | `DATABASE_URL` | string direta do Neon | conexão com o banco (secreta) |
   | `WEB_CONCURRENCY` | `2` | o plano free tem 512 MB de RAM |
   | `GUNICORN_THREADS` | `4` | idem |
   | `POOL_MIN` / `POOL_MAX` | `1` / `4` | poucas conexões por worker |
   | `STATEMENT_TIMEOUT_MS` | `15000` | o computador gratuito do Neon é pequeno |

   O Render injeta `PORT`; o `gunicorn.conf.py` usa essa porta.
4. Criar o serviço e aguardar o build. Testar `https://<servico>.onrender.com/api/health`:
   deve responder `"status": "ok"` com ~1,5 milhão de registros.

## 3. Frontend no Render (Static Site)

1. **New + → Static Site** → mesmo repositório.
2. Root Directory `projeto/frontend` · Build Command vazio (ou `echo ok`) ·
   Publish Directory `public`.
3. Em **Redirects/Rewrites**, adicionar:

   | Source | Destination | Action |
   |---|---|---|
   | `/api/*` | `https://<servico>.onrender.com/api/*` | Rewrite |

   Assim o navegador fala só com o site e a chamada `/api` é repassada ao backend
   (sem CORS), como o Nginx fazia no Docker Compose.
4. Abrir a URL do Static Site: o topo deve mostrar **API online · 1.504.514 registros**.

## 4. Observações de operação

- **Plano gratuito do Render:** o backend dorme após 15 min sem acessos; o primeiro
  acesso depois disso leva ~30–60 s. O Neon também suspende após 5 min ocioso e
  acorda sozinho (o pool de conexões revalida as conexões antes de usá-las).
- Para manter online até 11/12/2026, um monitor (ex.: UptimeRobot) pode consultar
  `https://<servico>.onrender.com/api/health` a cada 5 minutos; desligá-lo depois.
- Credenciais só em variáveis de ambiente (Render) e na sessão do terminal; o
  `.gitignore` já exclui `projeto/.env` e os arquivos de dados.
