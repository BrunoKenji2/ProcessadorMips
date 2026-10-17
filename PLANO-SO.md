# PLANO-SO.md — Sistema Operacional sobre o ProcessadorMIPS

Plano de trabalho que atravessa os dois repositórios (`ProcessadorMips` e `../Compiladores`).

## Princípio que guia as decisões

**Nenhuma solução pode servir só ao caso sem preempção.** Cada mecanismo é escolhido considerando os
dois modos, para que o Marco 2 não precise ser refeito no Marco 3.

Esse princípio já descartou duas opções que pareciam boas:

- **Retorno ao SO via `JR $ra`** — funciona só na saída *voluntária*. Numa preempção o programa é
  interrompido no meio e não executou `JAL` nenhum, então não há `$ra`. Descartado em favor de
  `HALT` como trap.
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
        HD (ROM, só leitura)           Memória de instruções (RAM)
     ┌──────────────────────┐        ┌───────────────────────────┐
     │ slot k em k*128:     │        │ [0..L-1]    SO            │
     │ [k*128]   tamanho    │ ──┐    │                           │
     │ [k*128+1] instruções │   │    │                           │
     └──────────────────────┘   └──▶ │ [L..255]    programa      │
                              cópia  └───────────────────────────┘
                                              │
                                    JAL L  ───┤ programa roda
                                    HALT  ◀───┘ devolve o controle
```

`L` = `LIMITE_USUARIO`, parâmetro de compilação do Verilog. **`0` = não existe espaço de usuário**,
que é o comportamento de hoje (sem deslocamento de banco, `HALT` congela). Standalone e SO já são
builds diferentes — trocam o `test.txt` — então isso não custa registrador nem opcode.

### As decisões, e o que cada uma faz pela preempção

| Decisão | Marco 2 | Marco 3 |
|---|---|---|
| **`HALT` = devolve o controle** (em modo usuário salta para `ENDERECO_FIM`) | saída voluntária do programa | continua sendo a saída voluntária; o timer entra como **segunda causa**, em outro vetor |
| **Banco por hardware**, deslocado quando `pc < L` | SO não salva/restaura nada ao retomar | **essencial** — na preempção o programa não coopera; os registradores dele ficam congelados e os do SO reaparecem intactos |
| **Modo derivado do PC no instante do writeback** | o `JAL` do SO entrega o `$ra` no banco do *usuário*, que é quem vai executar o `JR` | continua valendo: `JR epc` leva o PC para ≥ L e o modo troca sozinho, sem bit de estado |
| **Vetores fixos no SO** | um vetor: "programa terminou" | entra o segundo: "timer" — o SO sabe o que houve **pelo endereço onde acordou**, sem ler flag |
| **Relocação pelo compilador** (`--base-codigo`) | um programa, base fixa | ⚠️ aperta — ver "decisões em aberto" |

⚠️ **Detalhe que custou caro e é fácil de errar:** o modo tem de ser lido **no instante do
writeback**, não travado no fetch. O `pc` avança na posedge e o banco escreve na negedge seguinte,
então quando o `JAL` grava, o `pc` já está no destino. É isso que faz o endereço de retorno cair no
banco do *usuário* — que é o correto, porque é o programa que vai executar o `JR` de volta. Travar o
modo no fetch inverteria isso e o programa não enxergaria o próprio `$ra`.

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
| 4 | `LIMITE_USUARIO` + banco por modo + `HALT` como trap | `CPU.v`, `ProgramCounter.v` | **alto** |
| 5 | ✅ `HD.v` + `gera_hd.py` (monta o `hd.txt`, slots fixos de 128) + `sim/tb_hd.v` | novo | baixo |
| 6 | ROM → IRAM com porta de escrita | `ROMSinglePort.v` → `IRAM.v` | **alto** — mexe no fetch |
| 7 | `LHD` e `SWI` — usar os opcodes livres `001001`/`001010` e os slots G/H do `MUX8` | `Controle.v`, `CPU.v` | médio |
| 8 | Builtins `lerHD` / `escreveInstr` | `semantic.c`, `assembler.c` | baixo |
| 9 | `--base-codigo`, `--base-pilha`, `--topo-globais` | `assembler.c`, `main.c` | baixo |
| 10 | Prólogo do `main` (salvar `$ra`/`$fp`) | `assembler.c`, tirar 2 `if` | médio — muda todos os binários |
| 11 | `so.txt` | `../Compiladores/entradas/` | baixo |
| 12 | `sim/run.sh so <programa>` — montar `test.txt` + `hd.txt` | `sim/` | baixo |

**Critério de aceite:** `sim/run.sh so areaTriangulo 6 4` imprime 12 e volta ao SO; `sim/run.sh
todos` continua com os 10 corretos.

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

`../Compiladores/entradas/so.txt`, compilado com base 0:

```c
void main(void)
{
    int i;
    int base;
    int tam;

    base = 0;            /* slot do programa 0; o programa k fica em k*128 */
    tam = lerHD(base);
    i = 0;
    while (i < tam) {
        escreveInstr(128 + i, lerHD(base + 1 + i));
        i = i + 1;
    }
    executar();          /* JAL para a area de usuario */
    /* o programa volta para ca via HALT */
}
```

Restrições ao escrever (todas somem se as pendências saírem antes): só `<`, `<=`, `==`; nenhuma
declaração dentro de laço; nenhuma sentinela negativa. E, para o Marco 3, **`k * 128` com o literal
não funciona** — multiplicação por constante vira `MULTI`, que o compilador codifica como `OR`
(B-03 do compilador). Até o B-03 sair, guarde o 128 numa variável: `s = 128; base = k * s;`.

---

## Marco 3 — Preempção

### O que já vai estar pronto

- **Banco por modo** — a troca de contexto dos registradores é automática, custo zero
- **`HALT` como trap** — o mecanismo de vetor já existe; o timer é só uma segunda causa
- **Modo derivado do PC** — `JR epc` restaura o modo sozinho

### O que entra

| | Por quê |
|---|---|
| **Timer** | contador que dispara periodicamente |
| **`EPC`** | o PC do programa interrompido. O `$ra` não serve: não houve `JAL` |
| **Segundo vetor** | `ENDERECO_TIMER`, separado do `ENDERECO_FIM` |
| **Tabela de processos** | no SO, em C- |

### O ponto que decide o desenho

São duas voltas ao SO, com naturezas diferentes:

| | Programa coopera? | `EPC` importa? | O SO faz |
|---|---|---|---|
| **`HALT`** | sim, executou a instrução | não — o processo morreu | libera o slot, escolhe o próximo |
| **Timer** | não, foi interrompido no meio | **é tudo** — é o único jeito de voltar | guarda o `EPC` no descritor, escolhe o próximo |

Como são vetores diferentes, o SO não precisa ler causa nenhuma: ele **está** no tratador certo.
Quando aparecer uma terceira causa (syscall, opcode inválido), aí sim vale um vetor único + um
registrador de causa.

**Caso de borda que não é problema:** se o timer disparar exatamente no `HALT`, o programa é
preemptado com o `EPC` apontando para o próprio `HALT`; ao ser retomado ele re-executa e termina
normalmente. **`HALT` é idempotente**, então qualquer prioridade funciona.

---

## Decisões em aberto

**Onde fica o limite SO/usuário.** O 128 é chute. Os 10 programas cabem em [128..255] (maior:
`buscaArray`, 80) — o `sort` (154) saiu do corpus justamente por não caber. Se o SO couber em 64, a
área de usuário vira 192 palavras. Dá para medir depois de escrever o SO e só trocar o parâmetro.

**Relocação vai apertar no Marco 3.** Preempção só faz sentido com ≥2 processos residentes, e dois
processos em bases diferentes não podem compartilhar um binário compilado com `--base-codigo` fixo.
As saídas são um registrador-base somado no fetch (relocação em hardware, o caminho certo) ou
relocação em software na cópia — que **é possível** em C-, ao contrário do que parecia: o endereço
fica nos bits baixos da palavra, então somar 128 ao número inteiro desloca o alvo sem tocar no
opcode, e o opcode se extrai com `palavra / 8192 / 8192`. Custa ~20 instruções no laço.
**Não invista muito no `--base-codigo`.**

**A RAM de 64 palavras.** Hoje SO e programa disputam as mesmas 64. Com preempção e 2 processos
residentes, cada um precisa da sua região. Provavelmente força alargar o endereço de 6 para 10 bits
no Marco 3 — o que exige trocar o `63` literal espalhado por `assembler.c` (~8 lugares).

**Proteção de memória.** Um `J` bugado que leve o PC abaixo de `L` põe o programa rodando com os
registradores do kernel. A correção seria um trap de "modo usuário não pode saltar abaixo de `L`".
Registrado como decisão consciente, não como esquecimento.
