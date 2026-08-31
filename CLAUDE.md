# CLAUDE.md — ProcessadorMIPS

Contexto para agentes trabalhando neste repositório. Leia antes de editar qualquer coisa.

---

## 1. O que é

Processador **MIPS-like de 32 bits, single-cycle**, escrito em Verilog para a placa **Altera
DE2-115** (Quartus Prime). Não é um MIPS de verdade: palavra de instrução de 32 bits com layout
próprio, memória **endereçada por palavra** (`PC+1`, não `PC+4`), 64 registradores e um conjunto de
instruções desenhado sob medida para o compilador do repositório irmão **`../Compiladores`**.

Isso significa que **`Controle.v` e `binario.c` do compilador são um contrato**. Ver §7.

Projeto acadêmico. Comentários e nomes em português.

> **O que roda hoje, comprovado:** os 10 programas de `../Compiladores/binarios/` executam até o fim
> na simulação e **todos produzem o resultado correto** — incluindo as duas recursões (`gcd`,
> `factorial`). Ver §8 para a tabela e §9 para os defeitos que isso *não* absolve.

---

## 2. Build e simulação

### Quartus (síntese para a placa)

Top-level é **`CPU`** (`ProcessadorMIPS.qsf:42`). Abra `ProcessadorMIPS.qpf`. Não há `.sdc`, então
não há análise de tempo — o design roda a ~5 Hz e fecha por folga, não por projeto.

Não há Quartus nesta máquina; só é possível simular.

### Simulação com Icarus Verilog (`sim/`)

Existe um harness próprio, e ele é a única forma de testar sem placa:

```bash
bash sim/run.sh areaTriangulo 6 4      # um programa, com os valores de input()
bash sim/run.sh todos                  # a bateria dos 10
VERBOSE=1 bash sim/run.sh gcd 48 18    # traço instrução a instrução
```

`sim/run.sh` compila o design e roda `../Compiladores/binarios/<prog>.bin`. Quatro detalhes não
óbvios, todos já tratados pelo script — mexa com cuidado:

1. **`-g2012` é obrigatório.** `RAMDualPortDualClock.v:17-23` declara `integer i` num `begin/end`
   sem nome, o que Verilog-2001 não permite; com `-g2005` o Icarus recusa o design inteiro.
2. **`UnidadeProcessamento.v` fica fora da lista de fontes.** É legado morto e não elabora (§10).
3. **`ExtensorBit14.v` entra manualmente** — `CPU.v:84` o instancia mas ele não está no `.qsf`.
4. **Cada execução acontece num diretório temporário.** `ROMSinglePort.v:25` tem o nome do arquivo
   hardcoded (`test.txt`) e o lê relativo ao diretório de trabalho, então o script monta um dir por
   programa. O `test.txt` versionado **nunca é tocado**.

O testbench (`sim/tb_cpu.v`) precisa zerar à mão o estado que a FPGA zera no power-on mas a simulação
deixa em `X` — `DivFreq.counter` e o banco de registradores inteiro. Sem isso o design não sai do
lugar (H-01 e H-02 em `BUGS.md`). Ele também sobrescreve `DivFreq.FREQ` para 1: o valor real,
10.000.000, daria 10M ciclos de fonte por ciclo de CPU.

O fim de programa é detectado pelo sinal `halt` (o compilador emite `HALT` no fim do `main`). O
detector é necessário porque **o `HALT` do hardware não para de verdade**: com o botão pressionado —
o padrão deste testbench — `ProgramCounter.v:23-27` zera o PC e reinicia o programa. Ver **H-04**,
que continua aberto e é o que falta para o `HALT` valer também na placa.

Há um segundo detector, legado, para binários gerados antes dessa mudança: sem instrução de parada,
o PC passa da última instrução e busca uma palavra de ROM não inicializada (`X`).

---

## 3. Hierarquia de módulos

`CPU.v` é um netlist estrutural plano, 14 instâncias, **todas por posição** (nenhuma por nome). Uma
troca de ordem de portas não gera erro, só um design errado.

```
CPU.v  (top)
├── DivFreq            clock 50 MHz → pulso de 1 ciclo a cada 10.000.001 (~5 Hz)
├── ProgramCounter     PC de 8 bits; trata reset, jump, branch, halt, handshake de I/O
├── brancher           recalcula jump|(branch&out1ULA) e repassa o endereço  [redundante]
├── MUX2 mux_jump_reg  instr[7:0] (J/JAL/BEQ)  |  rs[7:0] (JR)
├── ROMSinglePort      256×32, $readmemb("test.txt"), leitura em NEGEDGE
├── Controle           instr[31:26] → 18 sinais; combinacional puro, sem FSM
├── Registradores      64×32, escrita em NEGEDGE, 3 leituras assíncronas
├── MUX mux_reg_write_addr   rt[19:14] | rd[13:8] | 31 ($ra, p/ JAL) | 0
├── ExtensorBit14      instr[13:0] → 32 bits COM sinal  (só alimenta a ULA)
├── MUX mux_imm        rt | imm32
├── ULA                16 operações, 4 bits de controle
├── RAMDualPortDualClock  64×32, escrita em POSEDGE, leitura assíncrona
├── MUX8 mux_reg       ULA | RAM | switches | instr[13:0] | rs | JalAddress | hi | lo
├── MUX2 mux_ram_reg   outram | rs  → data_display
└── OutputMod → bcd → seg7 → HEX0..HEX6
```

**Relógio — a parte sutil.** `clk` não é onda quadrada, é **pulso de 1 ciclo de fonte**. Por ciclo de
instrução: na **posedge** o PC avança e o `SW` escreve na RAM; na **negedge** seguinte o banco de
registradores faz o writeback da instrução *corrente* e o registrador de instrução carrega a
*próxima*. Isso só funciona porque a ROM usa `<=` (não-bloqueante) e o banco usa `=` (bloqueante) na
mesma borda — é uma corrida real que hoje resolve certo. Leituras de RAM e de registrador são
assíncronas, então todo o caminho ULA+memória é uma nuvem combinacional com ~0,2 s para acomodar.

---

## 4. ISA

### Formato da instrução (32 bits)

Os campos não são definidos por constante nenhuma — saem do fatiamento em `CPU.v`:

| Campo | Bits | Onde é lido |
|---|---|---|
| opcode | `[31:26]` | `CPU.v:76` |
| rs | `[25:20]` | `CPU.v:78` — também a fonte do `OUTPUT` |
| rt | `[19:14]` | `CPU.v:78`; destino de tipo-I (`rTD=00`) |
| rd | `[13:8]` | `CPU.v:80` (`rTD=01`); destino de tipo-R **e do `INPUT`** |
| imediato | `[13:0]` | `CPU.v:84` → `ExtensorBit14`, **com sinal** |
| alvo de jump | `[7:0]` | `CPU.v:70` — **só 8 bits**, absoluto |

⚠️ **O alvo de desvio é `instr[7:0]`.** O compilador grava 26 bits (tipo J) ou 14 (BEQ), mas só os 8
inferiores chegam ao PC. Endereços são **absolutos**, nunca relativos: não há aritmética de PC em
lugar nenhum.

### Tabela de opcodes (`Controle.v:27-820`)

`✅` = exercitado pelos 10 programas e comprovado em simulação. `💥` = decodificado mas quebrado.

| Opcode | Instrução | ULA | Imed. | Escreve | Dest | |
|---|---|---|---|---|---|---|
| `000000` | ADD | `0000` | | ✔ | rd | ✅ |
| `000001` | SUB | `0001` | | ✔ | rd | ✅ |
| `000010` | MULT | `0010` | | ✔ | rd | ✅ 32 bits só; hi/lo mortos |
| `000011` | DIV | `0011` | | ✔ | rd | ✅ divisão inteira, sem resto |
| `000100` | AND | `0100` | | ✔ | rd | |
| `000101` | OR | `0101` | | ✔ | rd | ⚠️ é o opcode que o compilador usa para `MULTI` |
| `000110` | SLL | `1011` | ✔ | ✔ | rd | |
| `000111` | SRL | `1100` | ✔ | ✔ | rd | |
| `001000` | SLT | `0110` | | ✔ | rd | ✅ |
| `001001` | MFHI | — | | ✔ | rd | 💥 HI/LO nunca são escritos |
| `001010` | MFLO | — | | ✔ | rd | 💥 idem |
| `001011` | MOVE | — | | ✔ | rd | |
| `001100` | JR | — | | | — | ✅ |
| `001101` | JALR | — | | ✔ | rd | 💥 `controleJump=0` (`:304`) — **não salta** |
| `001110` | LA | — | | ✔ | rt | 💥 ULA em `X` → lê sempre `ram[0]` |
| `001111` | ADDI | `0000` | ✔ | ✔ | rt | ✅ |
| `010000` | SUBI | `0001` | ✔ | ✔ | rt | ✅ |
| `010001` | ANDI | `0100` | ✔ | ✔ | rt | |
| `010010` | ORI | `0101` | ✔ | ✔ | rt | |
| `010011` | **BEQ** | `1000` | | | — | ✅ **o único desvio que funciona** |
| `010100` | BNE | `1101` | | | — | 💥 `controleBranch=0` (`:451`) |
| `010101` | BGT | `0111` | | | — | 💥 `controleBranch=0` (`:471`) |
| `010110` | BGTE | `1010` | | | — | 💥 `controleBranch=0` (`:491`) |
| `010111` | BLT | `0110` | | | — | 💥 `controleBranch=0` (`:511`) |
| `011000` | SLE | `1001` | | ✔ | rd | ✅ (o comentário no fonte diz `//slt`, está errado) |
| `011001` | LW | `0000` | ✔ | ✔ | rt | ✅ |
| `011010` | SW | `0000` | ✔ | | — | ✅ |
| `011011` | LI | — | ✔ | ✔ | rt | ⚠️ estende com **zero**, não com sinal |
| `011100` | J | — | | | — | ✅ |
| `011101` | JAL | — | | ✔ | **31** | ✅ |
| `011110` | HALT | — | | | — | 💥 **emitido por todos os programas**; com o botão pressionado reinicia em vez de parar (H-04) |
| `011111` | OUTPUTMEM | `1111` | | | — | 💥 ULA `1111` indefinida → só mostra `ram[0]` |
| `100000` | OUTPUTREG | `1111` | | | — | ✅ |
| `100001` | OUTPUT RESET | — | | | — | |
| `100010` | INPUT | — | | ✔ | rd | ✅ |
| `100011` | SET (`==`) | `1000` | | ✔ | rd | ✅ |
| `100100` | DIVI | `0011` | ✔ | ✔ | rt | ✅ |
| `100101` | SLETI | `1001` | ✔ | ✔ | rt | ✅ |
| *default* | — | `X` | `X` | `X` | — | 💥 **todos os sinais em `X`** (`:799-817`) |

Existe `default`, então não há latch inferido — mas ele deixa `controleWriteRegs`, `controleMemWrite`,
`controleJump` e `controleBranch` em `1'bX`. Um opcode não decodificado (ex.: `SETLCD` = `100110`,
que o compilador emite) vira escrita arbitrária em registrador e RAM.

### ULA (`ULA.v`)

| Código | Op | `out_32` | `out1` |
|---|---|---|---|
| `0000`–`0101` | add, sub, mult, div, and, or | resultado | 0 |
| `0110` | `<` | 1/0 | `in1<in2` |
| `0111` | `>` | **0** | `in1>in2` |
| `1000` | `==` | 1/0 | `in1==in2` |
| `1001` | `<=` | 1/0 | `in1<=in2` |
| `1010` | `>=` | **0** | `in1>=in2` |
| `1011`/`1100` | `<<`/`>>` | resultado | 0 |
| `1101` | `!=` | **0** | `in1!=in2` |

⚠️ **Todas as comparações são sem sinal** (`input [31:0]`, sem `signed`) — confirmado em simulação:
`0 < -1` devolve **1**. Ver H-05, é o bug mais perigoso do projeto.

⚠️ `0111`, `1010` e `1101` forçam `out_32 = 0`: servem só como condição de desvio, nunca como
resultado em registrador. E como os desvios correspondentes estão desligados, são inúteis hoje.

`out_64` e `sign_hilo` são fixos em zero (os caminhos de 64 bits estão comentados, `ULA.v:33-37,45-48`).

---

## 5. Memória

| | Tamanho | Endereço | Arquivo |
|---|---|---|---|
| ROM (instruções) | **256** × 32 | 8 bits | `ROMSinglePort.v:5` |
| RAM (dados) | **64** × 32 | 6 bits | `RAMDualPortDualClock.v:5` |

### Como carregar um programa

`ROMSinglePort.v:25` faz `$readmemb("test.txt", rom)`. O formato é **texto puro: uma palavra por
linha, exatamente 32 caracteres `0`/`1`** — que é exatamente o que `../Compiladores/binario.c` emite.
Trocar de programa é copiar o arquivo:

```bash
tr -d '\r' < ../Compiladores/binarios/gcd.bin > test.txt   # depois recompilar no Quartus
```

O `tr` não é opcional: no checkout Windows os `.bin` estão com CRLF.

> O `README.md` deste repositório erra aqui: fala em `$readmemh` (é `$readmemb`) e em "32
> registradores" (são 64). Não confie nele; confie neste arquivo e no fonte.

⚠️ **`test.txt` e `GCD.txt` versionados estão obsoletos** — `test.txt` (158 linhas) não corresponde a
nenhum binário atual, e `GCD.txt` (48) é um build antigo de `gcd.bin` (51), com alvos de jump
diferentes. Regenere a partir de `../Compiladores/binarios/` em vez de reaproveitá-los.

### Mapa da RAM — colisão silenciosa por construção

O compilador põe as **globais descendo de 63** e a **pilha subindo de 0**, sem verificação de
encontro. E `CPU.v:92` liga o resultado de 32 bits da ULA nas portas de endereço de 6 bits: qualquer
endereço ≥ 64 **alia em silêncio**, sem erro.

Medido nos 10 programas: `$sp` nunca passou de 4 e no máximo 24 palavras foram escritas — folga
grande, mas nada no sistema impede o encontro.

---

## 6. Registradores

**64 registradores de 32 bits** (`Registradores.v:15`, endereços de 6 bits), com `regs[63]` = HI e
`regs[62]` = LO. Como `sign_hilo` é fixo em 0, **HI e LO nunca são escritos**.

⚠️ **`$zero` não é hardwired.** `regs[0]` é um registrador comum, sem reset. Na placa funciona porque
o Cyclone IV liga com os registradores em 0; em simulação **é `X` e o testbench precisa zerá-lo**.

Convenção de software (imposta pelo compilador, `../Compiladores/assembler.h:55-60` — o hardware não
verifica nada disso), usando só 32 dos 64 registradores:

`$zero`=0 · `$t0..$t25`=1..26 · `$aux`=27 · `$rf`=28 · `$fp`=29 · `$sp`=30 · `$ra`=31

`JAL` grava o retorno em 31 por decisão do hardware (`6'b011111` em `CPU.v:80`), o que casa com `$ra`.

---

## 7. Contrato com o compilador (`../Compiladores`)

**Os 10 programas usam apenas 20 opcodes distintos**, e 19 deles são decodificados corretamente,
com layout de campos batendo. É por isso que o sistema funciona:

`ADD SUB MULT DIV SLT JR ADDI SUBI BEQ SLE LW SW J JAL OUTPUT INPUT SET DIVI SLETI` **`HALT`**

O 20º, `HALT`, entrou com a correção do H-03 e é o único do conjunto ainda quebrado: na placa ele
reinicia o programa em vez de encerrá-lo (**H-04**).

Isso **corrige a moldura do `../Compiladores/BUGS.md`**: as 13 divergências de opcode do B-15, o
`MULTI`→`OR` (B-03) e o `SETLCD` (B-16) são todos de instruções que **não aparecem em nenhum binário
de referência**. São armadilhas latentes, não falhas ativas.

A assimetria de `INPUT` vs `OUTPUT` no `binario.c` **não é bug**: `INPUT` põe o registrador em
`[13:8]` porque é o campo de **destino** (`CPU.v:80`), e `OUTPUT` em `[25:20]` porque é o campo de
**fonte** (`CPU.v:94`). Coerente com o datapath.

**Ao adicionar uma instrução, confira o opcode contra `Controle.v` antes** — a maior parte da tabela
de `binario.c` nunca foi validada.

---

## 8. Estado real — o que foi comprovado rodando

Simulado com `sim/run.sh todos` (Icarus), binários regenerados do fonte e conferidos byte a byte
contra `../Compiladores/binarios/`. **Todo resultado abaixo confere com o algoritmo.**

| Programa | Instr. | Entradas | Saídas | Ciclos | Correto |
|---|---|---|---|---|---|
| areaTriangulo | 19 | 6, 4 | 12 | 20 | ✔ |
| volume | 25 | 2, 3, 4 | 24 | 26 | ✔ |
| factorial | 51 | 5 | 1, 1, 2, 6, 24, **120** | 153 | ✔ recursão |
| gcd | 52 | 48, 18 | **6** | 123 | ✔ recursão |
| input | 53 | 4 | 1, 1, 1, 1, 2 | 51 | ✔ |
| fibonacciI | 62 | 10 | **55** | 192 | ✔ |
| primo | 73 | 7 | **1** | 73 | ✔ |
| buscaArray | 78 | 10 20 30 40 50, busca 30 | **2** | 163 | ✔ |
| inverterArray | 95 | 1..6 | 6, 5, 4, 3, 2, 1 | 310 | ✔ |
| sort | 154 | 5 3 4 1 2 | 1, 2, 3, 4, 5 + 5 lixos | 715 | ✔ (ver nota) |

A contagem de instruções inclui o `HALT` final (uma por programa, 662 no total). As contagens de
ciclo **não mudaram** com ele: o `HALT` ocupa exatamente o ciclo em que antes se buscava a palavra
não inicializada.

Duas observações que **não são bugs de hardware**:

- **Todo `input()` também imprime o valor lido.** Sai do compilador (`assembler.c:479-481` emite um
  `OUTPUT` depois de cada `INPUT`) — é o B-28 do `../Compiladores/BUGS.md`, e aparece como as
  primeiras saídas de cada programa acima.
- **`sort` imprime 5 valores de lixo no fim.** O programa declara `int vet[5]` e imprime
  `while (i < 10)` — lê 5 posições além do vetor. É bug do programa de teste, não da máquina.

**Nunca validado em hardware real por este trabalho** — não há Quartus nesta máquina. Os `.sof` em
`../Compiladores/sofs/` (`GCD`, `GCDF`, `Sort10`) são bitstreams de execuções anteriores na placa.

---

## 9. Bugs conhecidos

Ver **`BUGS.md`**, com a separação entre o que foi **confirmado executando** e o que é leitura de
código. Os quatro que mais importam: **H-04** (o `HALT` recém-emitido reinicia em vez de parar —
virou o próximo da fila), H-05 (comparação sem sinal), H-06 (só `BEQ` desvia), H-07 (endereço de RAM
truncado sem aviso).

**Corrigido:** H-03 do lado do compilador — `HALT` passou a ser emitido no fim do `main`. Fechar de
vez depende do H-04.

---

## 10. Lixo do repositório

**Arquivos de 0 byte**, commitados vazios em `3b5927d` e nunca preenchidos — não procure conteúdo
neles: `analise_codigo.md`, `teste_jr.md`, `test_jr.v`, `test_ula_eq.v`, `MUX_8bits.v`.

**`UnidadeProcessamento.v` — morto e quebrado.** Não é instanciado por `CPU.v`, mas **está no
`.qsf`** (linha 181), então o Quartus ainda o analisa. Passa 13 argumentos para um módulo de 14
portas, com endereços de leitura e escrita trocados, e liga um `output reg` a uma saída de instância
(ilegal). Não elabora. Mantenha-o fora de qualquer lista de fontes.

**Nunca instanciados:** `ExtensorBit.v` (só a versão de 14 bits é usada).

**Problemas do `.qsf`:** `ExtensorBit14.v` não está listado, apesar de `CPU.v:84` instanciá-lo —
compila só porque o Quartus descobre `<entidade>.v` no diretório. E `single_port_rom_init.txt` é
referenciado (linha 189, como `AHDL_FILE`!) mas não existe — resquício do template.

**Descartável:** `*.vwf` (14 waveforms do simulador antigo do Quartus), `*.qar`/`*.qarlog`
(3 arquivos de backup), `*.rpt`, `DivFreq.v.bak`, `test.txt.bak`, `qar_info.json`.

---

## 11. Armadilhas ao editar

1. **Todas as instâncias em `CPU.v` são posicionais.** Reordenar portas de um módulo não gera erro,
   só um design silenciosamente errado. Ao mexer numa lista de portas, revise `CPU.v`.
2. **Larguras não batem em 8 pontos e o Icarus/Quartus preenche ou trunca calado** — inclusive o
   endereço de RAM de 32→6 bits (`CPU.v:92`) e `2'b00` atribuído a um `reg` de 1 bit
   (`Controle.v:425,707,728`). Compile com `-Wall` e leia os avisos antes de assumir que é ruído.
3. **`reset` só zera o PC; não inibe o datapath.** Enquanto estiver ativo, a instrução 0 é
   re-executada a cada ciclo. Hoje é inofensivo só porque o preâmbulo do compilador é
   `ADDI $sp,$sp,0`. Não alongue o pulso de reset do testbench.
4. **Ao acrescentar um opcode**, replique o bloco inteiro de 18 atribuições. O `default` não é rede
   de segurança: ele deixa tudo em `X`. E confira contra `../Compiladores/binario.c`.
5. **A ordem `[255:0]` da ROM com `$readmemb` é ambígua** entre padrões — o Icarus avisa e adota o
   comportamento de 1364-2005. Se trocar de simulador, confirme que o programa carrega a partir do
   endereço 0.
6. **`brancher.v` e `ProgramCounter.v` recalculam a mesma condição** de desvio. Mudar uma sem a outra
   quebra os desvios de forma difícil de rastrear.
