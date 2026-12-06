# PLANO-SO.md — Sistema Operacional sobre o ProcessadorMIPS

Plano de trabalho que atravessa os dois repositórios (`ProcessadorMips` e `../Compiladores`).

## Princípio que guia as decisões

**Nenhuma solução pode servir só ao caso sem preempção.** Cada mecanismo é escolhido considerando os
dois modos, para que o Marco 2 não precise ser refeito no Marco 3.

Esse princípio já descartou duas opções que pareciam boas:

- **Retorno ao SO via `JR $ra` executado pelo programa** — funciona só na saída *voluntária*. Numa
  preempção o programa é interrompido no meio e não executa nada. Descartado em favor de `HALT` como
  trap. (A volta escolhida em 2026-11-03 usa o `$ra` **do SO**, mas quem salta é o hardware, no
  `HALT` e no timer — ver "As decisões".)
- **Banco de registradores deslocado pelo compilador** (`--base-registradores`) — o SO e o programa
  usariam os mesmos registradores físicos, e numa preempção o SO teria de salvar todos antes de
  agir. Descartado em favor de banco por hardware.

---

## Marco 1 — Base confiável ✅ FEITO

Os 10 programas do corpus atual rodam e todos dão o resultado certo (`sim/run.sh todos`,
conferido em 2026-10-12).

| Programa | Instr. | Resultado |
|---|---|---|
| imprime21 | 6 | 21 ✔ (sem `input()`) |
| areaTriangulo | 19 | 12 ✔ |
| contador | 22 | 5 4 3 2 1 ✔ (sem `input()`) |
| volume | 25 | 24 ✔ |
| factorial | 47 | 120 ✔ (recursão) |
| fibonacciI | 62 | 55 ✔ |
| primo | 73 | 1 ✔ |
| maiorArray | 77 | 40 ✔ (usa `>`) |
| buscaArray | 80 | 2 ✔ |
| potencia | 49 | 1024 ✔ (substituiu o `sort`, 154, que não cabia na área de usuário) |

**Feito neste marco:**

- **`HALT` no fim do `main`** (B-06). Os binários passaram de 652 para 662 instruções; saídas e
  ciclos inalterados. É a base do mecanismo de trap do Marco 2.
- **HI/LO removidos do banco** (H-10). `regs[62]` e `regs[63]` viraram registradores comuns — o
  banco alto do SO pode usar 32–63 inteiro. Liberou dois slots do `MUX8` e dois opcodes.
- **Detector de `halt` no testbench**, substituindo a detecção por memória não inicializada.

- **H-04 corrigido** — o `HALT` segura o PC incondicionalmente. Junto com o item acima, o programa
  encerra de verdade, na simulação e na placa. Este é o ponto que vira **trap** no Marco 2.

---

## Marco 2 — SO sem preempção

**Objetivo:** o SO lê um programa do HD, escreve na memória de instruções, executa, e recebe o
controle de volta.

### Arquitetura

```
        HD (ROM, só leitura)           Memória de instruções (IRAM, 1024)
     ┌──────────────────────┐        ┌───────────────────────────┐
     │ slot k em k*128:     │        │ [0..L-1]     SO (896)     │
     │ [k*128]   tamanho    │ ──┐    │                           │
     │ [k*128+1] instruções │   │    │                           │
     └──────────────────────┘   └──▶ │ [L..1023]    programa     │
                              cópia  └───────────────────────────┘
                                              │
                                    JAL L  ───┤ programa roda
                                    HALT  ◀───┘ devolve o controle
```

`L` = `LIMITE_USUARIO`, parâmetro de compilação do Verilog (`CPU.v`, padrão 896, o da placa com o
SO; o `sim/run.sh` usa 0 para os programas sozinhos e 896 no modo `so`). Era 128, com a IRAM de 256,
até 2026-11-03 (item 13). **`0` = não existe espaço de usuário**, que é o processador de antes do SO (sem
deslocamento de banco, `HALT` congela). Standalone e SO já são builds diferentes — trocam o
`test.txt` — então isso não custa registrador nem opcode.

### As decisões, e o que cada uma faz pela preempção

Revistas em 2026-11-03. A troca de contexto é **em software** (o SO salva e restaura os
registradores do programa) e a RAM é **seccionada** (cada processo tem a sua seção).

| Decisão | Marco 2 | Marco 3 |
|---|---|---|
| **`executar()` é uma chamada de função**: o salto para o programa grava o `$ra` **do SO** (`regs[63]`) | `JAL 896` | todo `executar` grava o `$ra` do SO, também com destino em registrador → precisa do `JALR` (H-09) |
| **Toda volta ao SO salta para o `$ra` do SO**, logo depois do `executar()` — sem endereço fixo no SO | `HALT` em modo usuário | `HALT` e timer pelo mesmo caminho; o SO distingue pela `CAUSA` |
| **Banco por modo**: SO em `regs[32..63]`, programa em `regs[0..31]` | o programa não alcança o `$ra` do SO | o SO roda sem tocar nos registradores do programa até salvá-los (o papel do `$k0`/`$k1` do MIPS) |
| **Modo preso à instrução** (gravado no fetch) | o `$ra` do `JAL 896` cai no banco do SO | a instrução interrompida pelo timer termina o writeback no banco dela |
| **RAM seccionada**: em modo usuário o endereço ganha o prefixo da seção | SO e programa em metades separadas | uma seção por processo, escolhida pelo SO |
| **Troca de contexto em software**: no SO, o bit 5 do número do registrador escolhe o banco (32 + r = registrador r do programa), então `SW`/`LW` comuns alcançam o banco do programa | `definirSecao` + `restauraContexto` no menu (contexto zerado = começo limpo) | `salvaContexto`/`restauraContexto`: 31 registradores + `EPC` por processo |
| **Relocação de código pelo SO**, na cópia | um programa, base 896 | ainda um programa por vez na IRAM: a cada troca entre programas diferentes o SO **recopia o código** do HD (swapping; dados e contexto ficam na seção da RAM). Ver "Limite SO/usuário" |

**Por que o `$ra` do SO e não o do programa:** o programa sobrescreve o próprio `$ra` a cada `JAL`
(no 4a, só os 4 programas sem chamada de função terminaram com o 65 do `JAL 128`). O banco por modo
deixa o `regs[63]` fora do alcance do programa.

**Por que o modo preso à instrução:** a primeira versão (4a) derivava o modo do `pc` a todo momento.
Como o `pc` avança na posedge e o banco escreve na negedge seguinte, o `JAL 128` gravava o `$ra` no
banco do *programa* — o certo quando quem voltava era o programa, por `JR`. Agora quem precisa do
`$ra` é o SO, então o modo tem de ser o **da instrução**, travado junto com o fetch. Isso também
elimina a regra antiga de "só entrar na área de usuário por salto".

**Como ficou o 4a (2026-11-03):** o modo vira o bit 5 dos três endereços do banco
(`{modo_so, campo[4:0]}`, `CPU.v`). O compilador só gera registradores 0..31, então o bit 5 estava
sempre livre.

O `$zero` não precisou de hardwire: nada grava nele em nenhum dos bancos. O alocador do compilador só
gera nomes `$tN`, que o enum de `assembler.h` desloca para 1..; o `$zero` só aparece escrito à mão
no `assembler.c`, e sempre como operando lido (ver `../Compiladores/CLAUDE.md`, "Registradores").

### Pendências que bloqueiam

Precisam sair **antes** de escrever o SO em C-:

| | O que quebra no SO | Onde |
|---|---|---|
| **B-12** | declaração dentro de laço realoca a cada iteração; o SO é um `while(1)` e vaza `$sp` | `intermediario.c` |
| ~~**B-01**~~ | ✅ resolvido — `>`, `>=`, `!=` montados com `SLT`/`SLET`/`SET` | `assembler.c` |
| **H-05** | comparação sem sinal — sentinela negativa em tabela de processos compara errado | `ULA.v` |

### Trabalho, em ordem

Rodar `sim/run.sh todos` depois de **cada** item.

| # | Item | Onde | Risco |
|---|---|---|---|
| 1 | **B-12** — içar declarações locais para o prólogo | `intermediario.c` | baixo, suíte cobre |
| 2 | ✅ **B-01** — `>`, `>=`, `!=` por troca de operandos (feito no assembler, não no intermediário: B-33) | `assembler.c` | baixo, só opcodes validados |
| 3 | **H-05** — comparação com sinal | `ULA.v` | baixo |
| 4a | ✅ `LIMITE_USUARIO` + banco por modo (SO em `regs[32..63]`); `HALT` ainda congela | `CPU.v`, `sim/tb_cpu.v`, `sim/run.sh` | médio |
| 4b | ✅ Modo preso à instrução; `JAL 128` grava o `$ra` do SO; `HALT` em modo usuário salta para o `regs[63]`; `so.txt` faz `output(999)` na volta | `CPU.v`, `ProgramCounter.v`, `sim/tb_cpu.v`, `so.txt` | **alto** |
| 5 | ✅ `HD.v` + `gera_hd.py` (monta o `hd.txt`, slots fixos de 128) + `sim/tb_hd.v` | novo | baixo |
| 6 | ✅ ROM → IRAM com porta de escrita (`we=0` até o item 7; `sim/tb_iram.v` testa a escrita) | `ROMSinglePort.v` → `IRAM.v` | **alto** — mexe no fetch |
| 7 | ✅ `LHD rt, imm(rs)` (`001001`, entrada G do `MUX8`) e `SWI rt, imm(rs)` (`001010`), espelhando `LW`/`SW`; testados por `sim/probes/lhd_swi.bin` | `Controle.v`, `CPU.v` | médio |
| 8 | ✅ Builtins `lerHD(e)`, `escreveInstr(e, v)`, `executar(e)` (ver `../Compiladores/CLAUDE.md`, "Builtins") | `util.c`, `semantic.c`, `intermediario.c`, `assembler.c`, `binario.c` | baixo |
| 9 | ✅ RAM seccionada: 64 → 2048 palavras, leitura síncrona; o SO enxerga o endereço físico, o programa vê a seção 1, `{4'd1, 0, endereço[5:0]}` (substitui `--base-pilha`/`--topo-globais`) | `RAMDualPortDualClock.v`, `CPU.v`, `sim/tb_cpu.v` | médio |
| ~~10~~ | ~~Prólogo do `main` (salvar `$ra`/`$fp`)~~ — desnecessário: o programa não volta por `JR $ra` | — | — |
| 11 | ✅ `so.txt` (só de ida, até o item 4) e `binarios/so.bin` | `../Compiladores/entradas/` | baixo |
| 12 | ✅ `sim/run.sh so <programa>`: `so.bin` no `test.txt` e o programa sozinho no slot 0 de um `hd.txt` montado na hora; o `todos` roda 3 programas assim | `sim/` | baixo |
| 13 | ✅ IRAM e PC de 8 → **10 bits** (1024 palavras, `PC_BITS` no `CPU.v`); `LIMITE_USUARIO` 128 → **896**: SO em [0..895], um programa por vez em [896..1023]; `so.txt` reloca com +896 e faz `JAL 896` | `CPU.v`, `ProgramCounter.v`, `brancher.v`, `sim/`, `so.txt`, `test.txt` | médio |
| 14 | ✅ Para o menu (vários programas, um por vez) e o Marco 3: **bit 5 do banco no SO** (32 + r = registrador r do programa) e **`SECAO rs`** (`100111`) com o registrador `secao` no endereço da RAM; `run.sh nucleo` e o probe `sim/probes/contexto.bin`. Bateria idêntica (o `secao` liga em 1) | `CPU.v`, `Controle.v`, `sim/` | médio |
| 15 | ✅ Builtins `definirSecao(s)` (`SECAO`), `salvaContexto(e)` e `restauraContexto(e)` (31 `SW`/`LW` com os registradores 33..63, o registrador r em `e + r`). Os 10 `.bin` e o `so.bin` recompilam idênticos | `assembler.c`, `assembler.h`, `binario.c`, `util.c` | baixo |
| 16 | ✅ `so.txt` em laço (menu, 131 instruções; inválido → 7777, volta → 999): escolhe o programa k nas chaves, copia para o 896, `definirSecao(k+1)`, `restauraContexto` e `executar(896)`; `run.sh menu` e `+fim_entradas` no testbench (termina quando a lista de escolhas e entradas acaba) | `so.txt`, `sim/` | médio |

**Critério de aceite:** `sim/run.sh so areaTriangulo 6 4` imprime 12 e volta ao SO; `sim/run.sh
todos` continua com os 10 corretos. ✅ **Cumprido em 2026-11-03** (item 4b): imprime `6 4 12`, o
`HALT` do programa em pc=146 volta ao SO em pc=65, o SO imprime `999` e para no próprio `HALT`
(pc=67). Os 10 programas, carregados um a um, fazem o mesmo.

### Formato do HD

Gerado por `python gera_hd.py <programas...>` a partir de `../Compiladores/binarios/`:

```
[k*128]                 T = tamanho do programa k, em instruções (0 = slot vazio)
[k*128+1 .. k*128+T]    as instruções
[resto do slot]         zeros (o arquivo sai com exatamente 2**ADDR_WIDTH linhas)
```

**Slots fixos de 128 palavras**, o tamanho da área de usuário [128..255]: o slot é a imagem do que
vai para a IRAM, e o que não cabe no slot também não caberia lá (o `gera_hd.py` recusa programa com
mais de 127 instruções). Não há diretório: o programa *k* está sempre em `k*128`, e a lista acaba no
primeiro slot com T = 0 — ou no 16º, se todos estiverem ocupados. Trocou o layout anterior
(diretório com N e endereço de cada cabeçalho, programas colados) em 2026-10-17, depois que o
`sort` (154) saiu e o maior programa passou a ser o `buscaArray` (80).

`HD.v` lê na **posedge**: o endereço vem da instrução corrente e o dado fica pronto para o writeback
da negedge seguinte. `ADDR_WIDTH=11` (2048 palavras = 16 slots; os 10 programas ocupam os slots
0–9). Se o limite SO/usuário mudar (ver "Decisões em aberto"), o slot muda junto: `--slot` no
`gera_hd.py` e `SLOT` no `sim/tb_hd.v`.

### O SO

`../Compiladores/entradas/so.txt`, compilado com base 0. A relocação é do SO (decidido em
2026-11-02): o compilador e o `gera_hd.py` geram e guardam os programas para a base 0, e o laço de
cópia soma a base no alvo de `J`/`JAL`/`BEQ` — o alvo fica nos bits baixos da palavra, então somar
na palavra inteira não toca no opcode.

O SO atual é o **menu** (item 16, 2026-11-04), 131 instruções:

```c
void main(void)
{
    int k;               /* tudo declarado no topo: B-12 */
    int base;
    int tam;
    int i;
    int w;
    int op;
    int sempre;
    int slot;

    sempre = 1;
    slot = 128;
    while (sempre == 1) {
        k = input();                  /* numero do programa nas chaves; o eco do input() o mostra */
        base = k * slot;              /* o 128 numa variavel: k * 128 viraria MULTI = OR (B-03) */
        tam = lerHD(base);
        if (tam == 0) {
            output(7777);             /* slot vazio; 9999 nao cabe no imediato (B-13) */
        } else {
            i = 0;
            while (i < tam) {
                w = lerHD(base + 1 + i);
                op = w / 4096 / 4096 / 4;     /* opcode = w >> 26; nao /8192 (B-13) */
                if (op == 28) w = w + 896;    /* J   */
                if (op == 29) w = w + 896;    /* JAL */
                if (op == 19) w = w + 896;    /* BEQ */
                escreveInstr(896 + i, w);
                i = i + 1;
            }
            definirSecao(k + 1);
            restauraContexto(base + 192);   /* (k+1)*128 + 64: contexto zerado, $sp = 0 */
            executar(896);                  /* JAL 896: grava o $ra do SO (regs[63]) */
            output(999);                    /* o HALT do programa volta para ca */
        }
    }
}
```

**Validado em 2026-11-04 (item 16):** `sim/run.sh menu 0 6 4  5 5  1  0 3 7  12  6 30` roda
`areaTriangulo` (12), `factorial` (120), `imprime21` (21), `areaTriangulo` de novo (10), o slot vazio
12 (7777) e `buscaArray` (2); cada programa volta ao SO em pc=127 e o SO imprime 999. A validação
`k < 15` saiu no mesmo dia: só os slots 0..9 têm programa e 10..15 dão `tam = 0`. Sem ela, um k ≥ 16
dá a volta no HD (o 16 roda o programa 0). A base era um laço de somas (k voltas); virou
`k * slot`, com o 128 numa variável para cair no `MULT` entre registradores — `k * 128` viraria
`MULTI`, que o hardware executa como `OR` (B-03). O `factorial` rodado **duas vezes seguidas** (`menu 5 5  5 5`) usa na
segunda vez a mesma RAM de quando roda sozinho (maior endereço 24) — com o `$sp=2` herdado da
primeira seria 26: é o `restauraContexto` do contexto zerado que recomeça o programa limpo. Na
bateria, os 10 programas sozinhos ficaram idênticos e, pelo SO, os 29 outputs dos programas têm os
mesmos valores e pcs (o índice anda 1 por causa do eco da escolha, o primeiro output). O `test.txt`
da placa recebeu o `so.bin` novo.

O histórico abaixo é dos SOs anteriores (um programa só, slot 0, `JAL` no 64).

**Validado em 2026-11-02, sem o retorno:** compilado (66 instruções), com o `areaTriangulo` no slot 0
do HD e entradas 6 e 4, o SO copia e reloca as 19 instruções, salta para o 128 e o programa imprime
**12** e para no `HALT` em pc=146 (`sim/run.sh so areaTriangulo 6 4`). Os 10 programas do corpus,
carregados assim um a um, dão as mesmas saídas de quando rodam sozinhos na base 0; o `todos` repete
3 deles (`areaTriangulo`, `potencia`, `maiorArray`).

**Com a volta (item 4b, 2026-11-03):** o `so.bin` passou para 68 instruções (`JAL 128` no 64,
`output(999)` em 65–66, `HALT` em 67). Nos 10 programas o `HALT` volta ao SO em pc=65, inclusive nos
6 que sobrescrevem o próprio `$ra` com chamadas de função; o SO imprime 999 e para em pc=67, 3
ciclos depois (4 desde o I/O por borda do botão, ver abaixo). Os 10 programas sozinhos continuam com saídas e ciclos idênticos. Ao fim, o `$ra=65`
está no banco do SO e o do programa vale 0.

**Com o banco por modo (item 4a, 2026-11-03):** saídas, ciclos e pc do `HALT` idênticos nas 20
execuções (10 sozinhos, 10 pelo SO). Pelo SO, o programa termina com o mesmo `$sp`/`$rf` de quando
roda sozinho, e o banco do SO sai intacto (`$sp=5`, as 5 variáveis do `so.txt`). O `$ra` do
`JAL 128` cai no banco do usuário (`$ra=65` no `areaTriangulo`).

⚠️ **O que falta para a volta servir: a RAM de dados.** Os registradores do SO já sobrevivem; a RAM
não. Antes do 4a o programa herdava o `$sp=5` do SO e empilhava depois das variáveis dele; agora
começa com o próprio `$sp=0` e escreve por cima de `RAM[0..4]`, onde estão `base`, `tam`, `i`, `w`,
`op` (no `so+potencia` o maior endereço escrito caiu de 11 para 6). Não muda o aceite do 4b (na
volta o SO só imprime e termina); muda assim que o SO precisar das variáveis depois de voltar.

**Resolvido com a RAM seccionada (item 9, 2026-11-03).** Antes, ao fim do `so+areaTriangulo`,
`RAM[0..4]` = `6 4 19 2013265920 30` (`base` e `tam` sobrescritos pelas entradas do programa); no
`so+potencia`, `2 10 175 0 2`. Depois: `0 19 19 2013265920 30` e `0 49 49 2013265920 30` — `base=0`,
`tam=i=` tamanho do programa, `w=` o `HALT`, `op=30`, nos 10 programas. Cada programa usa a seção 1
exatamente como usa a RAM sozinho (mesmas palavras e mesmo endereço máximo: 24 no `factorial`, 63 no
`buscaArray`). Saídas e ciclos idênticos nas 20 execuções.

**Clock de ~5 kHz e I/O por borda do botão (2026-11-03), para a placa.** A ~5 Hz o SO levava
minutos só copiando o programa (`so+areaTriangulo`: 716 ciclos ≈ 2,4 min; `so+buscaArray`: 2958 ≈
10 min). `DivFreq.FREQ` foi para 10000 (~5 kHz: ~0,6 s no pior caso). Com o clock rápido um aperto do
KEY0 dura milhares de ciclos, então o `ProgramCounter` passou a liberar o I/O só na borda do aperto
(sincronizado com o `clk`). Nas 20 execuções: saídas, pcs, registradores e RAM idênticos; cada I/O
custa 1 ciclo a mais (2 em vez de 1). **Ainda não testado na placa.**

**IRAM de 10 bits (item 13, 2026-11-03).** As validações acima foram feitas com a área de usuário
em 128; os pcs de programa citados nelas (146 etc.) hoje são 768 a mais (914 etc.). Depois do
alargamento, nas 20 execuções: saídas, ciclos, registradores e RAM idênticos, e os pcs de programa
exatamente +768; o `so.bin` continua com 68 instruções (`JAL 896` no 64). Probes `lhd_swi` e
`ula_bne`, `tb_iram` e `tb_hd` inalterados. O `test.txt` versionado (a IRAM da placa) recebeu o
`so.bin` novo — o antigo, com `JAL 128`, saltaria para dentro do SO.

Restrições ao escrever (todas somem se as pendências saírem antes): só `<`, `<=`, `==`; nenhuma
declaração dentro de laço; nenhuma sentinela negativa. E, para o Marco 3, **`k * 128` com o literal
não funciona** — multiplicação por constante vira `MULTI`, que o compilador codifica como `OR`
(B-03 do compilador). Até o B-03 sair, guarde o 128 numa variável: `s = 128; base = k * s;`.

---

## Marco 3 — Preempção

### O que já vai estar pronto

- **A volta ao SO** — o `HALT` já salta para o `$ra` do SO; o timer usa o mesmo caminho
- **Banco por modo** — o SO trabalha sem estragar os registradores do programa antes de salvá-los
- **Modo preso à instrução** — a instrução interrompida termina no banco dela
- **RAM seccionada** — o item 9 com a seção fixa em 1; aqui ela vira o registrador `secao`
- **IRAM e PC de 10 bits** — o item 13; o SO tem até 896 instruções
- **O SO alcança o banco do programa** — o item 14 (bit 5); a seção da RAM já é o registrador `secao`

### O que entra

| | Por quê | Onde |
|---|---|---|
| **Timer** | contador que só conta em modo usuário e recomeça a cada `executar`; no quantum, volta ao SO | `ProgramCounter.v`/novo |
| **`EPC`** | o pc em que o programa parou (a próxima instrução que ele executaria). O `$ra` do programa não serve: ele não executou nada | `ProgramCounter.v` |
| **`CAUSA`** | 1 = terminou (`HALT`), 2 = timer. As duas voltam para o mesmo lugar | `ProgramCounter.v` |
| **Builtins `lerEPC()`, `lerCausa()`** | o SO lê os dois pela entrada H do `MUX8` (livre) | `CPU.v`, compilador |
| ✅ **Bit 5 do banco no SO** (no lugar de `SWU`/`LWU`, decidido em 2026-11-04) | no SO, `{modo_so & ~campo[5], campo[4:0]}`: os números 32..63 alcançam `regs[0..31]`, o banco do programa. Nenhum opcode novo, e o SO pode usar qualquer instrução sobre os registradores do programa. No programa o bit 5 é ignorado. Testado pelo `sim/probes/contexto.bin` | `CPU.v` |
| **Builtins `salvaContexto(e)`, `restauraContexto(e)`** | expandem em 31 `SW`/`LW` com os registradores 33..63 (= 1..31 do programa; o `$zero` não precisa), o registrador r em `e + r`. O número do registrador vai na instrução, então não dá para fazer em laço no C- | compilador |
| **`JALR` funcionando (H-09)** | `executar(pcs[p])` tem destino em registrador e precisa gravar o `$ra` do SO | `Controle.v`, compilador |
| **Seção da RAM por processo** | ✅ hardware: registrador `secao` (4 bits, liga em 1) e instrução `SECAO rs` (`100111`, só no SO) no lugar do `4'd1` do item 9. Falta o builtin `definirSecao(s)`; o SO passa a seção já calculada (programa k → seção k+1) | `CPU.v`, `Controle.v`, compilador |
| **Contexto zerado na carga** | o preâmbulo dos programas é `ADDI $sp,$sp,0` (`assembler.c:369`), que só funciona com o `$sp` começando em 0. Ao carregar um programa, o SO zera as 32 palavras do contexto e grava o `pc` inicial: o primeiro `restauraContexto` põe os registradores em 0. Sem mudança no compilador, e a primeira entrada vira igual a uma retomada | `so.txt` |
| **Tabela de processos** | no SO, em C- | `so.txt` |

### Como o SO usa isso

```c
while (1) {
    p = proximo(p);
    restauraContexto(sec[p] + 64);    /* registradores 1..31; sec[p] = 128*(p+1) */
    definirSecao(p);                  /* proc_atual = p */
    executar(pcs[p]);                 /* JALR: volta aqui no HALT ou no timer */
    if (lerCausa() == 1) vivo[p] = 0;           /* terminou */
    else {
        salvaContexto(sec[p] + 64);             /* preemptado: guarda os registradores */
        pcs[p] = lerEPC();                      /* e onde parou */
    }
}
```

**Custo:** ~65 instruções por troca (31 salvas, 31 restauradas, controle). O quantum precisa ser bem
maior, por volta de 500 ciclos, ou o processador passa mais tempo trocando do que executando.

### Mapa da RAM (decidido em 2026-11-03; o item 9 já usa)

Seções de 128 palavras: o SO na 0, o processo `p` na `p+1`. Cada seção de processo tem 64 de dados
(o que o programa vê como 0..63: pilha subindo do 0, globais descendo do 63) e 64 de contexto, que
só o SO alcança.

```
[   0 ..   63]   SO: variáveis (o compilador gera o SO como qualquer programa)
[  64 ..  127]   SO: livre (tabela de processos)
[ 128 ..  191]   processo 0: dados          ← o que o programa vê como 0..63
[ 192 ..  223]   processo 0: contexto: +0 (192) o pc, +r (192+r) o registrador r, r = 1..31
[ 224 ..  255]   processo 0: livre (estado, slot do HD…)
[ 256 ..  383]   processo 1
...
[1280 .. 1407]   processo 9
[1408 .. 2047]   livre
```

Três condições, que o item 9 já cumpre para a seção 1:

1. **O endereço do programa é montado, não somado sem corte:** `{seção, 0, endereço[5:0]}`. O corte em
   6 bits vem antes da seção, então um endereço fora do normal (índice errado, pilha estourada) dá a
   volta dentro dos 64 do próprio programa — nunca alcança o contexto nem outra seção.
2. **Só o SO escreve no contexto:** em modo SO o endereço é físico (11 bits); os números 32..63 (banco do programa) só existem no SO.
3. **Processo novo começa limpo:** o SO zera o contexto ao carregar o programa.

Mesma ideia do projeto `Quartus-main` (contexto na seção do processo), com uma diferença: lá o
contexto fica no **início** da seção (+0..+32), dentro do alcance do programa, e só a convenção de
usar endereços ≥ 33 o protege — com o nosso compilador (pilha no 0) o primeiro `sw` o destruiria.

### As duas voltas ao SO

| | Programa coopera? | `EPC` importa? | O SO faz |
|---|---|---|---|
| **`HALT`** | sim, executou a instrução | não — o processo morreu | libera o slot, escolhe o próximo |
| **Timer** | não, foi interrompido no meio | **é tudo** — é o único jeito de voltar | salva o contexto e o `EPC`, escolhe o próximo |

As duas voltam para o mesmo ponto (depois do `executar()`), porque o compilador de C- não tem como
pôr código num endereço fixo; o SO distingue pela `CAUSA`.

**Caso de borda que não é problema:** se o timer disparar exatamente no `HALT`, o programa é
preemptado com o `EPC` apontando para o próprio `HALT`; ao ser retomado ele re-executa e termina
normalmente. **`HALT` é idempotente**, então qualquer prioridade funciona.

---

## Decisões em aberto

**Onde fica o limite SO/usuário.** ✅ **Decidido em 2026-11-03 (item 13): IRAM de 1024, SO em
[0..895] e um programa por vez em [896..1023].** O SO ganha espaço de sobra para o Marco 3 (deve ficar
entre 250 e 300 instruções) e o Marco 2 não muda de forma. O custo aparece com a preempção: só cabe
um programa na IRAM, então a cada troca entre programas diferentes o SO recopia o código do HD
(swapping). Medido no `so+buscaArray` (2958 ciclos, dos quais 108 do programa): ~2850 ciclos para
copiar 80 instruções, ~35 por instrução — ~0,6 s a ~5 kHz, contra ~65 ciclos para salvar e restaurar
o contexto. O quantum teria de ser de milhares de ciclos. Atenuante: pular a cópia quando o próximo
processo é o mesmo programa já carregado. **Saída se ficar lento:** baixar o `LIMITE_USUARIO` para
512 (4 lugares de 128, programas residentes) — só parâmetro e SO, o hardware já está com 10 bits.
Com programas residentes em bases diferentes, `executar(base)` precisa do `JALR` (H-09).

O histórico abaixo é de antes da decisão. Os 10 programas cabem em [128..255] (maior: `buscaArray`, 80) —
o `sort` (154) saiu do corpus justamente por não caber. Medido em 2026-11-02, compilando esboços do SO
com vetores no lugar de `lerHD`/`escreveInstr` (tamanho parecido; os builtins devem sair um pouco
menores):

| Esboço | Instruções | Cabe em [0..127]? |
|---|---|---|
| Marco 2, cópia sem relocação | 53 | ✅ |
| Marco 2, cópia **com** relocação pelo SO | 85 | ✅ ~40 de folga para o tratador do `HALT` |
| Marco 3 mínimo: `carrega(slot, destino)` + 2 processos + tabela + round-robin, **sem** timer/`EPC` | 168 | ❌ |

O SO **não** cabe em 64, então a área de usuário não cresce para 192. **Para o Marco 2, 128 basta.**
**Para o Marco 3, 256 palavras de IRAM não bastam no total**: SO (~170+) e dois residentes (até 80
cada) somam mais de 300. O Marco 3 vai exigir alargar IRAM e PC de 8 para 9 ou 10 bits —
`ProgramCounter.v`, `CPU.v` (`addr_read_rom`, `JumpAddress`, `JalAddress`), `brancher.v` e o
`instr[7:0]` do alvo de desvio. O compilador já grava alvos de 26 (J) e 14 (BEQ) bits. Por isso a
IRAM do item 6 deve sair com `ADDR_WIDTH` parametrizado, mesmo ficando em 8 no Marco 2.

**Relocação vai apertar no Marco 3.** Preempção só faz sentido com ≥2 processos residentes, e dois
processos em bases diferentes não podem compartilhar um binário compilado com `--base-codigo` fixo.
As saídas são um registrador-base somado no fetch (relocação em hardware, o caminho certo) ou
relocação em software na cópia — que **é possível** em C-, ao contrário do que parecia: o endereço
fica nos bits baixos da palavra, então somar 128 ao número inteiro desloca o alvo sem tocar no
opcode, e o opcode se extrai com `palavra / 4096 / 4096 / 4` (= 2^26). ⚠️ **Não** `/ 8192`: imediato
acima de 8191 sai errado (B-13 do compilador — `8192` vira `-8192` e a divisão dá 0). Custa ~20
instruções no laço.
**Não invista muito no `--base-codigo`.**

**A RAM de 64 palavras.** ✅ Decidido e feito em 2026-11-03: 2048 palavras, seções de 128 (ver
"Mapa da RAM" no Marco 3; item 9 no Marco 2, registrador `secao` no Marco 3). Os programas continuam
compilados para 64 palavras, então o `63` literal do `assembler.c` não muda. A leitura passou a ser
síncrona (posedge, como o `HD.v`) para o Quartus usar blocos M9K: 2048 × 32 com leitura assíncrona
viraria ~65 mil flip-flops.

**Proteção de memória.** Um `J` bugado que leve o PC abaixo de `L` põe o programa rodando com os
registradores do kernel. A correção seria um trap de "modo usuário não pode saltar abaixo de `L`".
Registrado como decisão consciente, não como esquecimento.
