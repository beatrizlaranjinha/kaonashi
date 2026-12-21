# Kaonashi — Docker automatizado para benchmarks off-chain e on-chain

> **Importante:** este pacote deve ser colocado na **raiz do repositório**, na
> branch `groth16-and-benchmarks`. A branch `main` não contém os mesmos benchmarks
> Groth16. Estes ficheiros foram gerados e verificados estaticamente, mas **não foi
> possível executar um Docker build ou os testes reais neste ambiente**.

## Objetivo

Uma só execução para:

1. Construir uma imagem com Anchor **0.32.1**, Solana, Rust **1.89.0**, Cargo,
   Python e ferramentas de medição.
2. Copiar o código da branch para um **volume de trabalho isolado**, sem alterar
   os ficheiros do Git no computador do utilizador.
3. Criar e reutilizar uma keypair **descartável** do chairperson e uma keypair
   **persistente** para o deploy do contrato.
4. Sincronizar o **mesmo Program ID** no `Anchor.toml`, `declare_id!` e
   `zk-client/src/solana_client.rs` **antes do build**.
5. Gerar as **proving keys (PK)** e os respetivos módulos **verifying keys
   (VK)**, no **mesmo setup** para cada batch, registando SHA256 de ambos.
   As VK são inseridas no código **antes de compilar e fazer deploy**.
   As chaves existentes só são reutilizadas se os hashes corresponderem.
6. Executar benchmarks **Merkle + Groth16 off-chain**, cada Groth16 num
   processo separado, até batch **150**.
7. Para cada batch on-chain: **reset** da localnet, airdrop, **deploy** do
   contrato compilado com as VK corretas, iniciar API, gerar/submeter votos
   cifrados e recolher métricas.
8. Guardar os logs, estado de cada teste, medições Criterion, CSVs e gráficos
   em `docker-results/`.

## Pré-requisitos

- **Máquina Linux x86_64** (idealmente com **64 GB RAM** para testar 150;
  requisitos reais dependem do circuito e da execução), Docker Engine com
  Docker Compose v2 e espaço em disco livre generoso (sugestão: **100 GB+**).
- Acesso à internet na máquina para obter a imagem, dependências e crates.
- Portas **8899** e **3000** disponíveis no anfitrião.
- A execução é para uma **localnet descartável** e testes académicos, **nunca**
  para produção, mainnet ou utilização com keys reais.
- `network_mode: host` é usado de propósito para manter os URLs hard-coded
  `127.0.0.1:8899` e `127.0.0.1:3000` do repositório. É uma abordagem
  apropriada à máquina Linux isolada de benchmarks, não a um host partilhado.

## Instalação e execução

No computador/servidor Linux com Docker:

```bash
git clone https://github.com/beatrizlaranjinha/kaonashi.git
cd kaonashi
git switch groth16-and-benchmarks
```

Extrair o conteúdo deste ZIP **na raiz** da pasta `kaonashi/`, mantendo as
subpastas. Devem surgir:

```text
kaonashi/
├── docker-compose.yml
├── .dockerignore
├── docker/
│   ├── Dockerfile
│   ├── run_all.sh
│   ├── patch_runtime.py
│   ├── summarize.py
│   └── .env.example
└── README_DOCKER.md
```

Executar um único comando:

```bash
docker compose run --build --rm kaonashi
```

**A primeira execução** transfere ferramentas e compila os projetos; os
setups Groth16 grandes podem consumir muitos GB de RAM. Não é recomendado
executar batch 150 no Mac com 8 GB. Os volumes de build e os arquivos de
chaves/resultados são reutilizados em futuras execuções.

## Tamanhos e compatibilidade

| Benchmark | Tamanhos por defeito | Estado |
|---|---|---|
| Merkle standalone | 10 a 10 000 folhas | Implementado na branch |
| Groth16 off-chain | 2, 10, 25, 50, 75, 100, **150** | Implementado na branch |
| On-chain via API + Anchor | 10, 50, 100 | Implementado na branch |
| On-chain batch **150** | 150 | **Experimental**: este pacote altera uma cópia temporária do contrato e do script de votos; só a execução real pode confirmar compatibilidade e limites da Solana. |

O batch **150 on-chain não é considerado aprovado** até aparecer `OK` em
`status.tsv` **e** uma linha válida no CSV. Não assumir que um batch válido
no Groth16 off-chain é automaticamente aceite na blockchain.

## Configuração opcional

Criar `.env` na raiz (ou copiar `docker/.env.example`):

```bash
cp docker/.env.example .env
```

Por defeito estão ligados `RUN_MERKLE=1`, `RUN_OFFCHAIN=1`, `RUN_ONCHAIN=1`.
Para experimentar primeiro só os tamanhos pequenos:

```bash
OFFCHAIN_SIZES="2 10" ONCHAIN_SIZES="10" docker compose run --build --rm kaonashi
```

Para executar **apenas** Groth16 off-chain e evitar Solana:

```bash
RUN_ONCHAIN=0 RUN_MERKLE=0 docker compose run --build --rm kaonashi
```

Para executar **apenas** on-chain até 100 (sem 150 experimental):

```bash
RUN_MERKLE=0 RUN_OFFCHAIN=0 ONCHAIN_SIZES="10 50 100" docker compose run --build --rm kaonashi
```

Se `ONCHAIN_REPETITIONS=1` (default), cada batch fornece uma medição localnet,
sem reutilizar repetidamente o mesmo payload. Valores maiores causam múltiplos
rollups sobre a mesma ballot e **alteram a contagem final**, não equivalendo
simplesmente a vários conjuntos de votos independentes.

`CONTINUE_ON_ERROR=1` guarda os testes bem-sucedidos mesmo que um batch maior
falhe; a execução termina com código diferente de zero se houver falhas.

## Onde ficam os resultados?

```text
docker-results/
├── keys/                # Keys de teste; NÃO fazer push
├── proving-keys/        # PKs grandes, reutilizadas
├── verifying-keys/      # VKs geradas para as PKs acima
├── key-manifests/       # SHA256 dos pares PK/VK
├── wallets/             # Wallets de teste; NÃO fazer push
├── criterion/           # Medições Criterion
├── benchmarks/          # CSV das submissões on-chain
├── ledger/              # Solana localnet descartável
├── runs/
│   └── <timestamp>/
│       ├── status.tsv
│       ├── logs/
│       ├── onchain.csv
│       ├── onchain_summary.csv
│       ├── groth16_criterion_medians.csv
│       └── figures/
└── latest-run.txt
```

A pasta `docker-results/` deve estar no `.gitignore` do projeto (adicionar
se necessário). Não a adicionar ao Git: contém secret keys, provas e dados
pesados. Os ficheiros do Git ficam inalterados; só é copiado e modificado o
workspace interno ao Docker.

**Verificar resultados:**

```bash
cat docker-results/latest-run.txt
# O caminho é dentro do container: converte /results para docker-results no host.
find docker-results/runs -name status.tsv -print
```

## Integridade criptográfica

A PK é gerada pelo **mesmo processo** que escreve a VK. Depois:

- Cada par é persistido juntamente com SHA256 das duas saídas.
- Antes do build/deploy e de cada benchmark, o script verifica os hashes.
- Se faltar uma chave ou um hash não corresponder, o script **para**, em vez de
  misturar uma PK nova com uma VK antiga.
- Os IDs do contrato são substituídos usando a **mesma keypair de deploy**.
- A aplicação compila **depois** da geração das VKs; não reutiliza um `.so`
  antigo para testar novos setups.

Isto verifica a **consistência dos artefactos gerados**, não substitui uma
verificação de produção nem a validação de provas na blockchain.

## Limitações e requisitos de validação

- Este pacote foi escrito com base na branch `groth16-and-benchmarks` visível
  no GitHub na data de preparação. Se o código mudar, o patch pára com erro
  em vez de alterar silenciosamente um ficheiro inesperado.
- O batch 150 on-chain pode falhar devido a limites do programa ou da rede.
- As medições de latência on-chain são *send-to-confirmed*, não apenas o tempo
  de CPU da verificação Groth16.
- Se o primeiro setup for interrompido a meio, um par incompleto fica bloqueado
  por segurança. Se o manifesto ainda não existir, os ficheiros parciais são
  movidos automaticamente para `docker-results/quarantine/` e é gerado um novo
  par. Se existir manifesto mas falhar a verificação, o processo pára, para
  evitar misturar chaves incompatíveis.
- Docker não estava disponível no ambiente de criação deste pacote: **não foi
  possível verificar o build real, o deploy ou os benchmarks na máquina-alvo**.
  Começa pelos batches 2/10; só considera o conjunto válido depois de cada
  etapa terminar com sucesso e os artefactos serem inspecionados.
