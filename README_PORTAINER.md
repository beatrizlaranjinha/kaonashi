# Kaonashi para Portainer Standalone

## O que muda face ao pacote anterior

**Não enviar `Kaonashi Docker Final.tar.gz` ao professor como um ficheiro para
importar numa Stack.** A Stack do Portainer aceita um ficheiro Compose, mas o
Compose anterior dependia do código-fonte montado a partir de uma pasta local.

Esta alternativa gera **uma imagem Docker que já inclui o código** e permite
executar tudo através da interface do Portainer, sem GitHub/terminal do lado do professor.

A imagem inclui ferramentas e código-fonte, mas NÃO inclui as keys geradas, nem
uma execução prévia dos benchmarks. As chaves são geradas na primeira execução
no volume persistente, verificadas por SHA256 antes do deploy, e só então são
usadas pelo contrato e pela API. A primeira execução poderá ser demorada.

## Passo A — Preparação pela pessoa que tem o repositório (uma só vez)

Extrair este ZIP na raiz do repositório `kaonashi`, branch
`groth16-and-benchmarks` (sem apagar os ficheiros existentes).

```bash
cd ~/Desktop/Universidade/ubi/kaonashi
git switch groth16-and-benchmarks
unzip -o ~/Downloads/kaonashi_portainer_standalone_patch.zip
git add docker/Dockerfile.portainer docker/portainer/ .github/workflows/publish-kaonashi-portainer.yml portainer-stack.yml README_PORTAINER.md
git commit -m "Publish self-contained Portainer benchmark image"
git push origin groth16-and-benchmarks
```

Aceder a `https://github.com/beatrizlaranjinha/kaonashi/actions` e confirmar que
`Publish Kaonashi Portainer image` terminou **com sucesso**.

**IMPORTANTE: o GHCR torna novos packages privados por defeito.** Para deploy
sem login, abrir o package `kaonashi-benchmarks` no GitHub > Package settings >
Change visibility > Public. Se preferires mantê-lo privado, o professor terá de
configurar uma credencial GHCR no Portainer. A imagem pública inclui o código-fonte
já público no repositório, e NÃO inclui chaves privadas.

Não mandar a Stack para o professor antes de o build terminar e de a imagem
estar disponível para `pull` anónimo (ou com credencial configurada).

## Passo B — Professor, só interface gráfica Portainer

Pré-requisitos: Docker Standalone em **Linux x86_64**, espaço em disco e RAM
suficientes (idealmente 64 GB+), internet para descarregar a imagem e crates
Rust, Portainer com permissão para criar stacks. O container usa **host networking**
para os URLs do projeto (Solana 127.0.0.1:8899 e API 127.0.0.1:3000), e por
isso não deve correr num servidor compartilhado ou com essas portas ocupadas.

1. Receber apenas `portainer-stack.yml`.
2. Portainer > Environment (Docker Standalone) > **Stacks** > **Add stack**.
3. Nome: `kaonashi`.
4. Opção **Upload** > selecionar `portainer-stack.yml`.
5. Na área de *Environment variables*, adicionar `RESULTS_PASSWORD` com uma
   palavra-passe forte de **pelo menos 12 caracteres**.
6. **Deploy the stack**. Os benchmarks arrancam automaticamente. O container
   `benchmarks` pode terminar com `Exited (0)` (tudo OK) ou `Exited (1)`
   (algum passo falhou; os resultados anteriores persistem). O serviço
   `resultados` permanece ativo para permitir downloads.
7. Ver os logs em **Containers > benchmarks > Logs**.
8. No browser, aceder a `http://IP_DO_SERVIDOR:8787/` e autenticar com
   utilizador `kaonashi` e a palavra-passe definida na Stack. Descarregar
   `RESULTADOS_KAONASHI_*.tar.gz` e enviar à equipa.

**Segurança:** a página de download usa HTTP Basic Auth, que NÃO cifra os
credenciais no transporte. Utilizar somente em rede LAN de confiança ou via
VPN/HTTPS reverso; não expor a porta 8787 publicamente à internet. O servidor
só disponibiliza `/results/exports`, **não** as chaves ou wallets.

**Evitar repetir:** o container `benchmarks` tem `restart: "no"`, para não
repetir benchmarks após concluírem. A Stack pode ser removida sem remover os
volumes; não eliminar volumes de resultados nem keys inadvertidamente.

## Tamanhos

- Off-chain: 2, 10, 25, 50, 75, 100 e 150 + Merkle standalone.
- On-chain: 10, 50 e 100; 150 é **experimental** (patch automático e limites
  da Solana podem impedir o sucesso, mesmo com as keys corretas).
- Sem resultados inventados: scripts só registam `OK` mediante sucesso real;
  o manifest PK/VK protege integridade entre execuções.

Para a **primeira execução pequena**, editar temporariamente no
`portainer-stack.yml`: `OFFCHAIN_SIZES: "2 10"`, `ONCHAIN_SIZES: "10"` e
`RUN_MERKLE: "0"`. Após sucesso, atualizar os valores e fazer redeploy. A
primeira execução dos benchmarks ainda NÃO foi verificada num Docker Linux.

## Diagnóstico

- **Image pull access denied:** imagem privada no GHCR. Torná-la pública ou
  adicionar credencial GHCR a Portainer.
- **Exit code 137:** provavelmente RAM insuficiente/OOM. Logs e volumes podem
  conter resultados parciais; `SIGKILL` não permite criar o arquivo final.
- **Container exit 1:** analisar `status.tsv` e logs; *não* reportar sucesso.
- **Falha no build da imagem:** ver o job no separador Actions antes de entregar
  ao professor; Dockerfile/copias não foram executados aqui.
- **Portas:** 8899 e 3000 não podem estar ocupadas por outros serviços; 8787
  fica reservado para os resultados.

## Limitação de validação

Sintaxe dos scripts, Python e estrutura Compose são verificáveis localmente,
mas o build real, o deploy Solana e os benchmarks dependem da máquina Linux.
O pacote **não é uma imagem já construída** até o job de publicação terminar.
