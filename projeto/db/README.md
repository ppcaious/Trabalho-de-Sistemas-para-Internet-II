# db-server (PostgreSQL 16)

Contêiner do banco de dados da aplicação. Sobe com `docker compose up --build`
a partir da pasta `projeto/`; na primeira execução cria o schema, importa os
arquivos de `data/` e cria os índices.

## Fontes de dados (dados.gov.br)

| Conjunto | Arquivo | Conteúdo |
|---|---|---|
| Gestão de Pessoas (Executivo Federal) - Aposentados | `APOSENTADOS_MMAAAA[_FULL].csv` | cadastro dos aposentados: nome, CPF mascarado, matrícula, órgão, cargo, tipo e fundamentação da aposentadoria, datas, provento |
| Gestão de Pessoas (Executivo Federal) - Carreiras/Cargos | `CARREIRA_MMAAAA.txt` | servidores ativos: nome, CPF mascarado, carreira, cargo, UF, órgão, mês, remuneração |

Repositório de arquivos: `https://repositorio.dados.gov.br/segrt/`
Dicionário de dados (Aposentados): `https://repositorio.dados.gov.br/segrt/1.20180829-DadosRecursos-Aposentados.pdf`

Os dois arquivos vêm em **latin-1**, separados por `;`, com campos preenchidos
com espaços até o tamanho fixo. O de carreiras tem duas linhas de cabeçalho e
um rodapé com totais. Só a base de ativos possui UF.

## Base de dados (arquivos em `data/`)

- `APOSENTADOS_052026_FULL.csv`: 412.354 aposentados (cadastro completo).
- `CARREIRA_082026.txt`: 1.092.160 servidores ativos (ago/2026).
- Total: ~1,5 milhão de registros. A primeira subida leva alguns minutos
  (importação + índices); as seguintes são imediatas porque o volume persiste.
- Os arquivos estão no `.gitignore` por passarem de 100 MB (limite do GitHub).
- `scripts/baixar_dados_completos.sh` baixa os mesmos arquivos do repositório
  do dados.gov.br, se for preciso restaurá-los. Depois é preciso recriar o
  volume: `docker compose down -v`.

O importador lê **todos** os arquivos `APOSENTADOS_*.csv` e `CARREIRA_*.txt`
que estiverem em `data/`.

## Modelo

```
ufs (sigla PK, nome)
cargos (id PK, nome UNIQUE)
orgaos (id PK, nome UNIQUE, sigla)
servidores (id PK, nome, cpf, matricula, situacao ATIVO|APOSENTADO,
            cargo_id FK, orgao_id FK, uf FK, codigo_carreira, classe, padrao,
            referencia, nivel, tipo_aposentadoria, fundamento_legal,
            diploma_legal, data_inatividade, ocorrencia_ingresso,
            data_ingresso, valor, mes_referencia)
```

## Tratamento e limpeza (init/20_importar.sh)

1. `COPY` do arquivo bruto para uma tabela de staging só com texto.
2. `texto_limpo()`: trim, espaços duplicados, acentos (`unaccent`), maiúsculas.
3. `data_segura()`: `DDMMAAAA` → `DATE`, inválida vira `NULL`.
4. `valor_seguro()`: `1.234,56` → `NUMERIC`.
5. Linhas vazias e rodapé (`TOTAL DA CARREIRA ...`, `TOTAL GERAL`) descartados;
   cargo/órgão normalizados.
6. Em ~120 linhas de aposentados a portaria contém `;` no texto; os campos
   excedentes são reunidos no campo da portaria para não deslocar datas e valor.

## Índices (init/30_indices.sql)

- btree em `nome`, `uf`, `cargo_id`, `orgao_id`, `situacao` e combinações.
- GIN `gin_trgm_ops` em `servidores.nome`, `cargos.nome`, `orgaos.nome`
  (busca por similaridade e `ILIKE '%...%'`).

## Conferindo

```bash
docker compose exec db psql -U app -d servidores -c "SELECT situacao, count(*) FROM servidores GROUP BY 1"
docker compose exec db psql -U app -d servidores -c "EXPLAIN ANALYZE SELECT * FROM servidores WHERE nome ILIKE '%MARIA%SILVA%' LIMIT 100"
```
