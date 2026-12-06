#!/bin/bash
# ============================================================================
# Carrega o banco do projeto em um PostgreSQL externo (ex.: Neon): cria o
# schema, importa os arquivos de db/data e cria os índices. É o equivalente, a
# partir do seu computador, ao que o contêiner `db` faz sozinho no Docker.
#
# Uso (na pasta projeto/), com a conexão DIRETA do Neon (sem "-pooler"):
#   export DATABASE_URL='postgresql://usuario:senha@ep-xxxx.regiao.aws.neon.tech/neondb?sslmode=require'
#   bash db/scripts/carregar_neon.sh
#
# Requer o cliente `psql`. Sem ele, rode dentro de um contêiner:
#   docker run --rm -it -e DATABASE_URL -v "$PWD/db":/db -w /db postgres:16-alpine \
#       bash scripts/carregar_neon.sh
#
# A credencial vem só da variável de ambiente: nada é gravado em arquivo.
# ============================================================================
set -euo pipefail

: "${DATABASE_URL:?defina DATABASE_URL com a string de conexão DIRETA do Neon}"
if [[ "$DATABASE_URL" == *-pooler* ]]; then
    echo "ERRO: use a conexão DIRETA do Neon (hostname sem '-pooler')." >&2
    exit 1
fi
command -v psql >/dev/null || { echo "ERRO: psql não encontrado (veja o uso no cabeçalho)." >&2; exit 1; }

cd "$(dirname "$0")/.."
export DADOS_DIR="${DADOS_DIR:-$PWD/data}"
export PGOPTIONS="-c statement_timeout=0 -c idle_in_transaction_session_timeout=0"
PSQL=(psql -v ON_ERROR_STOP=1 -q --dbname "$DATABASE_URL")

if [ "$("${PSQL[@]}" -At -c "SELECT to_regclass('public.servidores') IS NOT NULL")" = "t" ]; then
    echo "O banco já tem a tabela 'servidores'. Para recarregar do zero, apague as tabelas antes:" >&2
    echo "  psql \"\$DATABASE_URL\" -c 'DROP TABLE servidores, cargos, orgaos, ufs CASCADE'" >&2
    exit 1
fi

echo "[1/3] criando schema..."
"${PSQL[@]}" -f init/01_schema.sql
echo "[2/3] importando arquivos de $DADOS_DIR (leva alguns minutos)..."
bash init/20_importar.sh
echo "[3/3] criando índices (etapa mais demorada)..."
"${PSQL[@]}" -f init/30_indices.sql
# Marca as páginas como "visíveis": deixa o count(*) do /api/health rápido (index-only scan).
"${PSQL[@]}" -c "VACUUM (ANALYZE) servidores"
"${PSQL[@]}" -At -c "SELECT 'pronto: ' || count(*) || ' registros, banco com ' || pg_size_pretty(pg_database_size(current_database())) FROM servidores"
