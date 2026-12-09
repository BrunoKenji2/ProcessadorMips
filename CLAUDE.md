# CLAUDE.md — ProcessadorMIPS

Contexto para agentes trabalhando neste repositório. Leia antes de editar qualquer coisa.

---

## 1. O que é

Processador **MIPS-like de 32 bits, single-cycle**, escrito em Verilog para a placa **Altera
DE2-115** (Quartus Prime). Não é um MIPS de verdade: palavra de instrução de 32 bits com layout
próprio, memória **endereçada por palavra** (`PC+1`, não `PC+4`), 64 registradores e um conjunto de
instruções desenhado sob medida para o compilador do repositório irmão **`../Compiladores`**.

Isso significa que **`Controle.v` e `binario.c` do compilador são um contrato**. Ver §7.

Projeto acadêmico. Comentários e nomes em português. Comentário só quando diz o que o código não
diz (o porquê, o contrato com o compilador, a pinagem da placa); os que só repetiam a linha saíram
em 2026-12-08. Os rótulos `//ADD`, `//SUB`... do `Controle.v` ficam: são a única coisa que diz qual
instrução é cada opcode binário.

> **O que roda hoje, comprovado:** os 10 programas de `../Compiladores/binarios/` executam até o fim
> na simulação e **todos produzem o resultado correto** — incluindo a recursão (`factorial`) e o `>`
> (`maiorArray`). Ver §8 para a tabela e §9 para os defeitos que isso *não* absolve.

---

## 2. Build e simulação

### Quartus (síntese para a placa)

Top-level é **`CPU`** (`ProcessadorMIPS.qsf:42`). Abra `ProcessadorMIPS.qpf`. Não há `.sdc`, então
não há análise de tempo — o design roda a 50 Hz (`DivFreq.FREQ = 999999`, um ciclo a cada 20 ms) e fecha por folga, não
por projeto. A janela entre a negedge e a posedge seguinte (decodificação, ULA com divisão
combinacional, endereço da RAM) é de 20 ms; a entre a posedge e a negedge (leitura de RAM/HD até o
writeback) é sempre de 20 ns, qualquer que seja o `FREQ` — o `clk` é um pulso de 1 ciclo de fonte.
Subir mais o clock pede um `.sdc` que descreva esse `clk` gerado, para o TimeQuest medir a folga.

Não há Quartus nesta máquina; só é possível simular. O Icarus Verilog (e o toolchain do compilador)
estão no **WSL Ubuntu**, não no Windows — rode os comandos abaixo de lá.

### Simulação com Icarus Verilog (`sim/`)

Existe um harness próprio, e ele é a única forma de testar sem placa:

```bash
bash sim/run.sh areaTriangulo 6 4      # um programa, com os valores de input()
bash sim/run.sh todos                  # a bateria: os 10 programas, 3 deles via SO e o SO com preempção
bash sim/run.sh so areaTriangulo 6 4   # o SO (so.bin) roda o programa sozinho no slot 0 do HD (entra com 0 1 0)
bash sim/run.sh menu 1 3 3 5 7  5 10   # o SO do Marco 3: modo 1 (preempção), 3 programas (slots 3 5 7), entradas deles
bash sim/run.sh nucleo sim/probes/contexto.bin  # um .bin rodando como SO (cpu_so.vvp)
bash sim/run.sh nucleo sim/probes/preempcao_q3.bin  # o timer: o SO roda o programa em fatias de 3 instruções
bash sim/run.sh lcd                    # o LCD.v sozinho: cada frase na tela (sim/tb_lcd.v)
bash sim/run.sh trocas                 # o SO com 5 programas, quanta 0 16 7 3 1: confere cada troca de contexto
VERBOSE=1 bash sim/run.sh factorial 5  # traço instrução a instrução
```

**Verificador de trocas de contexto** (`+trocas` no `sim/tb_cpu.v`; o `run.sh` liga nos modos `so`,
`menu` e `trocas`). Confere, com o SO real, cada interrupção e cada volta:
1. o timer só dispara em instrução de programa, depois de exatamente `quantum` instruções executadas
   (a espera do KEY0 não conta), e deixa `CAUSA` = 2; um `HALT` deixa `CAUSA` = 1, mesmo quando o
   quantum acaba nele (contado à parte: "quanta acabando no HALT");
2. na interrupção, fotografa o programa: os 32 registradores do banco dele, os 64 dados da seção
   dele e o EPC;
3. quando o SO o retoma, o pc tem de ser o EPC da foto, e registradores e dados, idênticos a ela;
4. um programa que começa entra no 896 com os 32 registradores em 0.

Erros saem como `ERRO TROCA: ...`, e o resumo traz `TROCAS: n timers, ... erros` e as saídas de cada
programa (`SAIDAS programa k: ...`). `+quantum=N` troca o quantum que o SO escreveu (32, desde 2026-12-08; era 16) por N. Com
o arquivo `entradas_prog.txt` (linhas `slot valor`, do `ENTRADAS_PROG` do `run.sh`), cada programa lê
os `input()` da própria fila, e as saídas não dependem de como a preempção os intercala.

`sim/run.sh trocas` roda o SO com 5 programas (`contador`, `potencia`, `factorial`, `fibonacciI`,
`maiorArray`; slots 3 4 5 7 9) sem preempção e com os quanta 32, 16, 7, 3 e 1, e exige as mesmas saídas
em todos. Medido em 2026-12-08 (~5 min):

| Quantum | Ciclos | Interrupções (todas retomadas e conferidas) | Quantum acabando no `HALT` | Erros |
|---|---|---|---|---|
| 0 (modo 0) | 11049 | 0 | 0 | 0 |
| 32 (o do `so.c`) | 53650 | 20 | 0 | 0 |
| 16 | 99474 | 42 | 0 | 0 |
| 7 | 219581 | 100 | 1 | 0 |
| 3 | 501829 | 236 | 1 | 0 |
| 1 | 1489740 | 712 (toda instrução de programa) | 5 | 0 |

O verificador foi testado contra dois SOs com defeito de propósito: sem o `restauraContexto` na
volta, ele acusa os registradores zerados; com `pcs[k] = lerEPC() + 1`, acusa a volta no pc errado.

**LCD na simulação.** O `tb_cpu.v` imprime `LCD pedido: frase f, numero n` quando o SO executa a
instrução `LCD`, e `LCD tela: [linha 1|linha 2]` quando os 32 caracteres chegam ao LCD, remontados
dos pinos (o LCD lê o byte na descida do E). Ele também põe `CLKS_POR_US = 1` no `LCD.v`, para as
esperas do HD44780 não custarem milhões de ciclos. Mesmo assim a CPU simulada roda cerca de um milhão
de vezes mais rápido que na placa, então pedidos seguidos se atropelam e só o último vira tela (na
placa uma escrita leva ~2 ms, contra 20 ms por instrução). Para ver cada frase, `sim/run.sh lcd`
espera cada escrita terminar: 10 telas, com as 8 frases e números de 1 a 4 dígitos.

Testes de módulo, fora da CPU (cada um roda no diretório onde está o arquivo que ele lê):

```bash
iverilog -g2012 -o hd.vvp sim/tb_hd.v HD.v && vvp hd.vvp          # HD contra o hd.txt
iverilog -g2012 -o iram.vvp sim/tb_iram.v IRAM.v && vvp iram.vvp  # porta de escrita da IRAM (lê um test.txt)
```

Programas montados à mão ficam em `sim/probes/` e rodam pelo caminho: `bash sim/run.sh
sim/probes/lhd_swi.bin`. O `lhd_swi.bin` é gerado por `python sim/probes/lhd_swi.py` e faz à mão o
que o SO vai fazer: lê o HD, copia o `imprime21` para o 128 relocando o salto, e salta para lá
(saídas 19, 6, 77, 21; `HALT` em pc=133). O `contexto.bin` (`python sim/probes/contexto.py`) roda **como SO**, pelo `run.sh nucleo`: testa o bit 5 do banco (salva, zera e restaura registradores do programa com `SW`/`LW` comuns) e a instrução `SECAO` (saídas 0, 11, 22, 33, 5, 77, 0, 77, 192, 55). Os `preempcao_q*.bin`
(`python sim/probes/preempcao.py`) também rodam como SO e testam o **timer**: o SO roda um programa
em fatias de `q` instruções, lê a `CAUSA` e o `EPC` e retoma com `JALR` até o `HALT`. O programa
passa por `ADDI`, `ADD`, `SUBI`, `BEQ` tomado e não tomado, `J`, `SW`, `JAL`, `LW`, `JR` e um
`OUTPUT`. Saídas `15, 15, 7, 0` e o número de interrupções: `q0` 0 (sem preempção), `q1` 29 (passo
a passo, uma por instrução), `q3` 9, `q29` 1 (o `OUTPUT` é a 29ª instrução: o timer espera ele
completar e só então troca, nunca no meio da espera do botão).

`sim/run.sh` compila o design e roda `../Compiladores/binarios/<prog>.bin`. Cinco detalhes não
óbvios, todos já tratados pelo script — mexa com cuidado:

1. **`-g2012` é obrigatório.** `RAMDualPortDualClock.v:22-27` declara `integer i` num `begin/end`
   sem nome, o que Verilog-2001 não permite; com `-g2005` o Icarus recusa o design inteiro.
2. **`UnidadeProcessamento.v` fica fora da lista de fontes.** É legado morto e não elabora (§10).
3. **`ExtensorBit14.v` entra manualmente** — `CPU.v:155` o instancia mas ele não está no `.qsf`.
4. **Cada execução acontece num diretório temporário.** A `IRAM.v` lê `test.txt` (parâmetro
   `ARQUIVO`, que o `CPU.v` não muda) relativo ao diretório de trabalho, então o script monta um dir por
   programa. O `test.txt` versionado **nunca é tocado**.
5. **O design é compilado duas vezes.** `cpu.vvp` com `LIMITE_USUARIO = 0`, para os programas
   sozinhos, e `cpu_so.vvp` com `-Ptb_cpu.LIMITE_USUARIO=896`, para o modo `so` (banco por modo
   ligado). Nesse modo o resumo final mostra os dois bancos, `SO:` (`regs[32..63]`) e `usuario:`, as duas regiões da RAM (`RAM SO` e a seção do registrador `secao`) e as variáveis do `main` do SO em `RAM[0..9]`.
   O SO do Marco 3 roda uma rodada e termina no próprio `HALT` (`FIM: HALT`). Os modos `so` e `menu`
   ainda passam `+fim_entradas`, para que uma lista de entradas curta demais termine em `FIM: input()
   sem valor na lista` em vez de ir até o teto de ciclos. O `so` põe `0 1 0` (sem preempção, um
   programa, o slot 0) na frente das entradas dadas.

O testbench (`sim/tb_cpu.v`) precisa zerar à mão o estado que a FPGA zera no power-on mas a simulação
deixa em `X` — `DivFreq.counter` e o banco de registradores inteiro. Sem isso o design não sai do
lugar (H-01 e H-02 em `BUGS.md`; o `counter` já nasce em 0 no `DivFreq.v`, o testbench só
reforça). Ele também sobrescreve `DivFreq.FREQ` para 1: o valor real, 999999, daria 1.000.000 de ciclos de
fonte por ciclo de CPU.

O KEY0 começa **solto** e o testbench gera **um aperto por instrução de I/O**: enquanto um
`INPUT`/`OUTPUT` espera, o botão alterna a cada ciclo e o PC avança no primeiro aperto que o
sincronizador entrega — 2 ciclos por I/O. O `OUTPUT` é impresso uma vez, no ciclo em que o aperto o
libera. `+button_solto` deixa o botão sempre solto: o programa trava no primeiro I/O.

O fim de programa é detectado pelo sinal `halt` (o compilador emite `HALT` no fim do `main`). O
`HALT` segura o PC incondicionalmente (H-04 corrigido), então sem o detector a simulação ficaria
presa nele até o teto de ciclos — o detector é o que a encerra com o resumo. No modo `so`, o `HALT`
de um programa não encerra: ele volta ao SO (item 4b), e o testbench imprime uma linha `VOLTA:`.
Só o `HALT` do próprio SO encerra.

Há um segundo detector, legado, para binários gerados antes dessa mudança: sem instrução de parada,
o PC passa da última instrução e busca uma palavra de IRAM não inicializada (`X`).

---

## 3. Hierarquia de módulos

`CPU.v` é um netlist estrutural plano, 18 instâncias, **todas por posição exceto o `Timer` e o `LCD`** (os únicos ligados por nome). Uma
troca de ordem de portas não gera erro, só um design errado.

```
CPU.v  (top)
├── DivFreq            clock 50 MHz → pulso de 1 ciclo a cada 1.000.000 (50 Hz)
├── ProgramCounter     PC de 10 bits (`PC_BITS` no CPU.v); trata reset, jump, branch, halt, handshake de I/O,
│                      timer (EPC = próximo pc, CAUSA 1 = HALT / 2 = timer, volta ao $ra do SO)
│                      (I/O avança só no APERTO do KEY0: sincronizado + borda, 1 aperto = 1 I/O)
├── Timer              registradores `quantum` (QUANTUM rs) e `ciclos_prog`; sobe `timer` quando o
│                      quantum do programa acaba (Marco 3). Instância ligada por nome
├── LCD                LCD 16x2 (HD44780): a instrução LCD guarda frase e número no clk da CPU; a escrita
│                      roda no clock de 50 MHz (máquina de estados, frases gravadas, bcd). Ligado por nome
├── brancher           recalcula jump|(branch&out1ULA) e repassa o endereço  [redundante]
├── MUX2 mux_jump_reg  instr[9:0] (J/JAL/BEQ)  |  rs[9:0] (JR)
├── HD                2048×32, $readmemb("hd.txt"), leitura em POSEDGE; endereço = ULA (rs+imm), saída → MUX8.G
├── IRAM              1024×32, $readmemb("test.txt"), leitura (fetch) em NEGEDGE; escrita em POSEDGE só no SWI
│                      (endereço = ULA, dado = rt, we decodificado do opcode no próprio CPU.v)
├── Controle           instr[31:26] → 16 sinais; combinacional puro, sem FSM
├── Registradores      64×32, escrita em NEGEDGE, 3 leituras assíncronas + o regs[63] ($ra do SO) direto
├── MUX mux_reg_write_addr   rt[19:14] | rd[13:8] | 31 ($ra, p/ JAL) | 0
├── ExtensorBit14      instr[13:0] → 32 bits COM sinal  (só alimenta a ULA)
├── MUX mux_imm        rt | imm32
├── ULA                16 operações, 4 bits de controle
├── RAMDualPortDualClock  2048×32, escrita e leitura em POSEDGE; endereço montado no CPU.v (seções)
├── MUX8 mux_reg       ULA | RAM | switches | instr[13:0] | rs | JalAddress | HD | EPC/CAUSA (MFC0)
├── MUX2 mux_ram_reg   outram | rs  → data_display
└── OutputMod → bcd → seg7 → HEX0..HEX6
```

**Relógio — a parte sutil.** `clk` não é onda quadrada, é **pulso de 1 ciclo de fonte**. Por ciclo de
instrução: na **posedge** o PC avança, o `SW` escreve na RAM e a RAM e o HD leem o endereço da
instrução corrente; na **negedge** seguinte o banco de registradores faz o writeback (inclusive o
dado do `LW`/`LHD`) e o registrador de instrução carrega a *próxima*. Isso só funciona porque a IRAM
usa `<=` (não-bloqueante) e o banco usa `=` (bloqueante) na mesma borda — é uma corrida real que hoje
resolve certo. As leituras de registrador são assíncronas; as de RAM, HD e IRAM são síncronas (o que
permite ao Quartus usar blocos M9K).

---

## 4. ISA

### Formato da instrução (32 bits)

Os campos não são definidos por constante nenhuma — saem do fatiamento em `CPU.v`:

| Campo | Bits | Onde é lido |
|---|---|---|
| opcode | `[31:26]` | `CPU.v:90` |
| rs | `[25:20]` | `CPU.v:145` — também a fonte do `OUTPUT` |
| rt | `[19:14]` | `CPU.v:146`; destino de tipo-I (`rTD=00`) |
| rd | `[13:8]` | `CPU.v:151` (`rTD=01`); destino de tipo-R **e do `INPUT`** |
| imediato | `[13:0]` | `CPU.v:155` → `ExtensorBit14`, **com sinal** |
| alvo de jump | `[9:0]` | `CPU.v:72` — **só 10 bits** (`PC_BITS`), absoluto |

⚠️ **O alvo de desvio é `instr[9:0]`.** O compilador grava 26 bits (tipo J) ou 14 (BEQ), mas só os 10
inferiores chegam ao PC (eram 8 até 2026-11-03, com a IRAM de 256). Endereços são **absolutos**, nunca relativos: não há aritmética de PC em
lugar nenhum.

### Tabela de opcodes (`Controle.v:25-817`)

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
| `001001` | **LHD** | `0000` | ✔ | ✔ | rt | 🆕 `rt ← hd[rs+imm]`; era o MFHI. Testado por `sim/probes/lhd_swi.bin` |
| `001010` | **SWI** | `0000` | ✔ | | — | 🆕 `iram[rs+imm] ← rt`; era o MFLO. ⚠️ o compilador ainda emite `001010` para `SGET`/`ANDI`/`SGETI` (B-15) — hoje nenhum programa os gera |
| `001011` | MOVE | — | | ✔ | rd | |
| `001100` | JR | — | | | — | ✅ |
| `001101` | JALR | — | | ✔ | **31** | ✅ H-09 corrigido: salta para o `rs` e grava `pc+1` no `$ra`, como o `JAL`. Testado pelos `sim/probes/preempcao_q*.bin`; o compilador o emite no `executar(variável)` (2026-12-08) |
| `001110` | LA | — | | ✔ | rt | 💥 ULA em `X` → lê sempre `ram[0]` |
| `001111` | ADDI | `0000` | ✔ | ✔ | rt | ✅ |
| `010000` | SUBI | `0001` | ✔ | ✔ | rt | ✅ |
| `010001` | ANDI | `0100` | ✔ | ✔ | rt | |
| `010010` | ORI | `0101` | ✔ | ✔ | rt | |
| `010011` | **BEQ** | `1000` | | | — | ✅ **o único desvio que funciona** |
| `010100` | BNE | `1101` | | | — | 💥 `controleBranch=0` (`:411`) |
| `010101` | BGT | `0111` | | | — | 💥 `controleBranch=0` (`:429`) |
| `010110` | BGTE | `1010` | | | — | 💥 `controleBranch=0` (`:447`) |
| `010111` | BLT | `0110` | | | — | 💥 `controleBranch=0` (`:465`) |
| `011000` | SLE | `1001` | | ✔ | rd | ✅ (o comentário no fonte diz `//slt`, está errado) |
| `011001` | LW | `0000` | ✔ | ✔ | rt | ✅ |
| `011010` | SW | `0000` | ✔ | | — | ✅ |
| `011011` | LI | — | ✔ | ✔ | rt | ⚠️ estende com **zero**, não com sinal |
| `011100` | J | — | | | — | ✅ |
| `011101` | JAL | — | | ✔ | **31** | ✅ |
| `011110` | HALT | — | | | — | ✅ **emitido por todos os programas**; segura o PC (em modo usuário, volta ao SO: item 4b) |
| `011111` | OUTPUTMEM | `1111` | | | — | 💥 ULA `1111` indefinida → só mostra `ram[0]` |
| `100000` | OUTPUTREG | `1111` | | | — | ✅ |
| `100001` | OUTPUT RESET | — | | | — | |
| `100010` | INPUT | — | | ✔ | rd | ✅ |
| `100011` | SET (`==`) | `1000` | | ✔ | rd | ✅ |
| `100100` | DIVI | `0011` | ✔ | ✔ | rt | ✅ |
| `100101` | SLETI | `1001` | ✔ | ✔ | rt | ✅ |
| `100110` | LCD | — | ✔ | | — | ✅ só no SO: o `LCD.v` mostra a frase `imm[3:0]` com o número `rs[13:0]`; não espera o KEY0. Builtin `mostrarLcd` (2026-12-08); testado por `sim/run.sh lcd` |
| `100111` | SECAO | — | | | — | ✅ só no SO: `secao` ← `rs[3:0]` (escrito no `CPU.v`); testado pelo `sim/probes/contexto.bin` |
| `101000` | QUANTUM | — | | | — | ✅ só no SO: `quantum` ← `rs[15:0]` (0 = sem preempção); testado pelos `preempcao_q*.bin`; builtin `definirQuantum` (2026-12-08) |
| `101001` | MFC0 | — | ✔ | ✔ | rt | ✅ `rt` ← `EPC` (imm 0) ou `CAUSA` (imm 1), pela entrada H do `MUX8`. Nome do MIPS ("Move From Coprocessor 0"); chamava `LECTRL` até 2026-12-08. Os números 0/1 são nossos, não os do CP0 do MIPS (14/13). O compilador o emite nos builtins `lerEPC()` e `lerCausa()` (2026-12-08) |
| *default* | — | `X` | `X` | `X` | — | 💥 **todos os sinais em `X`** (`:798-816`) |

Existe `default`, então não há latch inferido — mas ele deixa `controleWriteRegs`, `controleMemWrite`,
`controleJump` e `controleBranch` em `1'bX`. Um opcode não decodificado (ex.: um opcode
acima de `101001`, que o compilador nunca emite) vira escrita arbitrária em
registrador e RAM.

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
Por isso o compilador monta `>`, `>=` e `!=` só com `SLT`, `SLET` e `SET` (B-01 do compilador):
`a > b` → `SLT b,a`; `a >= b` → `SLET b,a`; `a != b` → `1 - SET a,b`.

A ULA só tem saída de 32 bits: `MULT` perde o estouro e `DIV` não dá resto. O caminho de 64 bits
(`out_64`, `sign_hilo`), que nunca funcionou, foi removido junto com o HI/LO.

---

## 5. Memória

| | Tamanho | Endereço | Arquivo |
|---|---|---|---|
| IRAM (instruções) | **1024** × 32 | 10 bits | `IRAM.v`, `ADDR_WIDTH` = `PC_BITS` do `CPU.v`; com o SO: [0..895] SO, [896..1023] um programa por vez |
| RAM (dados) | **2048** × 32, seções de 128 | 11 bits (o programa vê 6) | `RAMDualPortDualClock.v:13`; endereço em `CPU.v:176-198` (`ende_ram`) |
| HD (programas do SO) | **2048** × 32 | 11 bits | `HD.v`, lido pelo `LHD` |

A RAM é **seccionada** (item 9 do `PLANO-SO.md`, "Mapa da RAM"): seções de 128 palavras, o SO na 0
e o programa na seção do registrador **`secao`** (4 bits, liga em 1; o SO o escolhe com a instrução `SECAO rs`, builtin `definirSecao`). Em modo SO o endereço é físico; em modo
programa é `seção * 128 + endereço[5:0]`, então o programa continua vendo 0..63 (pilha do 0, globais do
63) e nunca alcança os 64 de cima da seção, reservados ao contexto. Sem área de usuário
(`LIMITE_USUARIO = 0`), o endereço é cortado em 6 bits como sempre foi.

O HD é lido de `hd.txt`, gerado por `python gera_hd.py` a partir de `programas.txt`: 16 slots fixos
de 128 palavras, o programa *k* em `k*128` (tamanho na primeira palavra, 0 = slot vazio). Formato e
motivo em `PLANO-SO.md`, "Formato do HD"; teste em `sim/tb_hd.v`.

### Como carregar um programa

`IRAM.v` faz `$readmemb("test.txt", mem)`. O formato é **texto puro: uma palavra por
linha, exatamente 32 caracteres `0`/`1`** — que é exatamente o que `../Compiladores/binario.c` emite.
Trocar de programa é copiar o arquivo:

```bash
tr -d '\r' < ../Compiladores/binarios/factorial.bin > test.txt   # depois recompilar no Quartus
```

O `tr` não é opcional: no checkout Windows os `.bin` estão com CRLF.

> O `README.md` deste repositório erra aqui: fala em `$readmemh` (é `$readmemb`) e em "32
> registradores" (são 64). Não confie nele; confie neste arquivo e no fonte.

⚠️ **`test.txt` e `GCD.txt` versionados estão obsoletos** — `test.txt` (158 linhas) não corresponde a
nenhum binário atual, e `GCD.txt` (48) é um build antigo do `gcd`, programa que nem existe mais em
`../Compiladores/entradas/`. Regenere a partir de `../Compiladores/binarios/` em vez de reaproveitá-los.

### Mapa da RAM — colisão silenciosa por construção

O compilador põe as **globais descendo de 63** e a **pilha subindo de 0**, sem verificação de
encontro. E o `ende_ram` (`CPU.v:190-198`) liga o resultado de 32 bits da ULA nas portas de endereço de 6 bits: qualquer
endereço ≥ 64 **alia em silêncio**, sem erro.

Medido nos 10 programas: `$sp` nunca passou de 4 e no máximo 24 palavras foram escritas — folga
grande, mas nada no sistema impede o encontro.

---

## 6. Registradores

**64 registradores de 32 bits** (`Registradores.v`, endereços de 6 bits), **todos iguais e todos
utilizáveis**.

> **HI/LO foram removidos.** Até recentemente `regs[62]` e `regs[63]` eram LO e HI, escritos pelo
> caminho de 64 bits de `MULT`/`DIV` — que nunca existiu de fato (a ULA fixava `sign_hilo` em 0 e os
> trechos de 64 bits estavam comentados; tudo isso saiu da ULA em 2026-11-02, junto com os
> sinais `movhi`/`movlo` do `Controle`). Eram dois registradores inutilizáveis e uma armadilha: ligar
> o caminho de 64 bits no futuro destruiria o que estivesse neles. Removido o `if(hilo)`, os 64 são
> homogêneos. Validado: as 61 saídas dos 10 programas são idênticas, ciclo a ciclo.
>
> **O que ficou livre foi usado pelo SO:** os opcodes `001001` e `001010` viraram `LHD` e `SWI`, e
> a entrada G do `MUX8 mux_reg` (`controleRegInput = 110`) recebe a saída do HD. A entrada H (`111`)
> recebe o `EPC` ou a `CAUSA` (instrução `MFC0`, Marco 3).

⚠️ **`$zero` não é hardwired.** `regs[0]` é um registrador comum, sem reset. Na placa funciona porque
o Cyclone IV liga com os registradores em 0; em simulação **é `X` e o testbench precisa zerá-lo**.
Depois disso ele fica em 0 porque nada grava nele: o alocador do compilador nunca produz o
registrador 0, e nenhum caminho do hardware escreve lá (o `rTD = 11` do `MUX` de destino, que
seleciona `6'b0`, não é usado por nenhum opcode). Vale também para o `regs[32]`, o `$zero` do SO.

**Banco por modo (`CPU.v:92-149`, itens 4a e 4b do `PLANO-SO.md`).** Com o parâmetro
`LIMITE_USUARIO` diferente de 0, o flip-flop `modo_so` vira o bit 5 dos três endereços do banco: o
SO usa `regs[32..63]` e o programa, em `[LIMITE_USUARIO..]`, usa `regs[0..31]` — os mesmos de quando
roda sozinho. Com `LIMITE_USUARIO = 0` nada muda. O padrão no `CPU.v` é **896**, o que o Quartus usa com o `so.bin` no `test.txt`; o `run.sh` passa 0 ou 896 explicitamente. O compilador só
gera registradores 0..31.

**O bit 5 do número do registrador escolhe o banco, só no SO** (`{modo_so & ~campo[5], campo[4:0]}`).
No SO, 0..31 são os registradores dele (`regs[32..63]`) e **32..63 são os do programa**
(`regs[0..31]`): o registrador r do programa é o "32 + r". É assim que `salvaContexto` e
`restauraContexto` alcançam o banco do programa com `SW`/`LW` comuns, sem instrução nova. No programa
o bit 5 é ignorado: ele nunca alcança o banco do SO. O código normal do SO só usa 0..31; os números
32..63 só aparecem nos builtins de contexto.
O `writeAddr` exposto para depuração já é o registrador físico, com o bit do banco.

O `modo_so` é o **modo da instrução**: gravado na negedge, junto com o fetch (`pc < LIMITE_USUARIO`
do pc que a IRAM está lendo), e não recalculado quando o pc avança na posedge. É isso que faz o
`JAL 896` do `executar()` gravar o `$ra` no banco do **SO** (`regs[63]`). O `HALT` de programa
(`volta_so`) e o timer fazem o `ProgramCounter` saltar para esse valor, lido direto do banco
(`leituraRA_SO`, sem passar pela porta do `rs`, que a instrução interrompida pelo timer pode estar
usando): volta logo depois do `executar()`, mesmo que o programa tenha sobrescrito o próprio `$ra`.

**Timer (Marco 3, módulo `Timer.v`, instanciado no `CPU.v` como `timer_inst`).** O `CPU.v` só decodifica
o `QUANTUM` (`quantum_we`) e liga os fios; a contagem e o sinal `timer` ficam no módulo. O contador `ciclos_prog` conta as **instruções de
programa executadas** e zera sempre que o SO roda, então cada entrada no programa ganha um quantum
inteiro. Como o processador é monociclo, cada instrução executa em exatamente um ciclo: contar
instruções é contar ciclos de execução. Só não conta o ciclo em que um `INPUT`/`OUTPUT` espera o
KEY0 (`esperando_io`, do `ProgramCounter`): ali nada executa, e o processo não perde a vez enquanto
a pessoa responde, então o aperto sempre vai para ele. O quantum é escrito pelo SO com
`QUANTUM rs` (0 = sem preempção, o valor ao ligar). Na instrução que completa o quantum, o sinal
`timer` sobe: ela **termina** normalmente, o `EPC` recebe o pc seguinte dela (alvo do salto ou
desvio, ou `pc+1`), a `CAUSA` vira 2 e o PC salta para o `$ra` do SO. O `HALT` ganha do timer e
grava `CAUSA = 1`. O SO lê os dois com `MFC0` e retoma o programa com `JALR`. O hardware não grava o `EPC` na
RAM: ele só vale até a próxima interrupção, e o SO o copia para a sua tabela com o builtin
`lerEPC()` antes de rodar outro processo (decisão de 2026-12-08 no `PLANO-SO.md`: a RAM tem uma porta
de escrita só, que a instrução interrompida pode estar usando). O mesmo
`esperando_io` acende o **LEDR17** (saída `teste`): aceso = o processador espera o KEY0.

**LCD (Marco 3, módulo `LCD.v`, instanciado no `CPU.v` como `lcd_inst`).** O SO mostra o menu e o
programa que está rodando com `mostrarLcd(frase, numero)`, que vira `LCD rs, imm` (`100110`, só no
SO, sem esperar o KEY0: o `OUTPUT` esperaria um aperto a cada troca de processo). Ideia e protocolo
adaptados do `LCDController.v` do projeto processador-main. O módulo tem cinco blocos: (1) as 8
frases fixas, 16 caracteres por linha (função `texto`); (2) o pedido: a instrução guarda frase e
número e inverte o registrador `pedido`, no `clk` da CPU, e dois flip-flops levam o `pedido` ao
clock de 50 MHz (`clock`, antes do `DivFreq`); há pedido novo quando ele difere do último
atendido, e se chegarem dois durante uma escrita a tela fica com o último; (3) a tela: a frase,
e nas frases 2 a 6 o número nas 4 últimas colunas da linha 2, sem zeros à esquerda (o `bcd.v`
converte); (4) a sequência de bytes: 7 de inicialização (uma vez, depois dos 20 ms de ligar),
depois comando `80`, 16 caracteres, comando `C0`, 16 caracteres; (5) a máquina de estados
(`PARADO`, `PREPARA`, `SOBE_E`, `DESCE_E`) que põe cada byte nos pinos, dá o pulso no E e espera o
LCD (50 µs por byte, 2 ms no "limpa a tela"). Uma tela leva ~2 ms.

| Frase | Linha 1 | Linha 2 | Número |
|---|---|---|---|
| 0 | `SO MIPS   Modo? ` | `0=seq 1=preempc ` | — |
| 1 | `Quantos progs?  ` | `de 1 a 10       ` | — |
| 2 | `Qual programa?  ` | `escolha n.     #` | a escolha (1, 2…) |
| 3 | `Carregando do HD` | `programa       #` | o slot k |
| 4 | `Rodando         ` | `programa       #` | o slot k |
| 5 | `Timer: troca    ` | `tirou o prog   #` | o slot k |
| 6 | `Terminou        ` | `programa       #` | o slot k |
| 7 | `Fim da rodada   ` | `todos acabaram  ` | — |

Pinos no `.qsf`: `lcd_data[0..7]` = `L3 L1 L2 K7 K1 K2 M3 M5`, `lcd_rs` = `M2`, `lcd_en` = `L4`,
`lcd_rw` = `M1`, `lcd_on` = `L5`, `lcd_blon` = `L6` (tabela do LCD no manual da DE2-115; ⚠️ ainda
não testados na placa).

**Como o `ProgramCounter` faz a volta.** O pc seguinte sem interrupção é calculado uma vez, no bloco
combinacional `proximo` (`always @(*)` com `if/else`: salto, desvio tomado, `pc+1`, ou o mesmo pc
num I/O esperando). No `always @(posedge clk)` ele tem dois destinos: sem timer, `pc <= proximo`;
com timer, `epc <= proximo`, `causa <= 2` e `pc <= ra_so`. O `ra_so` é o `regs[63]` lido direto
(`leituraRA_SO`). A volta do `HALT` testa `volta_so` (= `modo_usuario`) dentro do `else if (halt)`; a do
timer não precisa, porque o `timer` já inclui o `modo_usuario`. A entrada `eh_io` (o `inputuse` do
`Controle`, ligado em `INPUT`, `OUTPUT` e `HALT`; era `enable` até 2026-12-07) e o `aperto` (borda
do KEY0: solto no ciclo anterior, apertado agora) formam o `esperando_io = eh_io && !halt && !aperto`,
que é a condição em que o PC trava, exposta como fio para o `Timer` e o LED.

Convenção de software (imposta pelo compilador, `../Compiladores/assembler.h:61-66` — o hardware não
verifica nada disso), usando só 32 dos 64 registradores:

`$zero`=0 · `$t0..$t25`=1..26 · `$aux`=27 · `$rf`=28 · `$fp`=29 · `$sp`=30 · `$ra`=31

`JAL` grava o retorno em 31 por decisão do hardware (`6'b011111` em `CPU.v:151`), o que casa com `$ra`.

---

## 7. Contrato com o compilador (`../Compiladores`)

**Os 10 programas usam apenas 20 opcodes distintos**, e 19 deles são decodificados corretamente,
com layout de campos batendo. É por isso que o sistema funciona:

`ADD SUB MULT DIV SLT JR ADDI SUBI BEQ SLE LW SW J JAL OUTPUT INPUT SET DIVI SLETI` **`HALT`**

O 20º, `HALT`, entrou com a correção do H-03/H-04 e funciona: segura o PC incondicionalmente.

Isso **corrige a moldura do `../Compiladores/BUGS.md`**: as 13 divergências de opcode do B-15, o
`MULTI`→`OR` (B-03) e o antigo `SETLCD` (B-16, corrigido em 2026-12-08) são todos de instruções que **não aparecem em nenhum binário
de referência**. São armadilhas latentes, não falhas ativas.

A assimetria de `INPUT` vs `OUTPUT` no `binario.c` **não é bug**: `INPUT` põe o registrador em
`[13:8]` porque é o campo de **destino** (`CPU.v:151`), e `OUTPUT` em `[25:20]` porque é o campo de
**fonte** (`CPU.v:145`). Coerente com o datapath.

**Ao adicionar uma instrução, confira o opcode contra `Controle.v` antes** — a maior parte da tabela
de `binario.c` nunca foi validada.

---

## 8. Estado real — o que foi comprovado rodando

Simulado com `sim/run.sh todos` (Icarus), binários regenerados do fonte e conferidos byte a byte
contra `../Compiladores/binarios/`. **Todo resultado abaixo confere com o algoritmo.**

| Programa | Instr. | Entradas | Saídas | Ciclos | Correto |
|---|---|---|---|---|---|
| imprime21 | 6 | — | 21 | 8 | ✔ sem `input()` |
| areaTriangulo | 19 | 6, 4 | 12 | 25 | ✔ |
| contador | 22 | — | 5, 4, 3, 2, 1 | 72 | ✔ sem `input()` |
| volume | 25 | 2, 3, 4 | 24 | 33 | ✔ |
| factorial | 47 | 5 | **120** | 146 | ✔ recursão |
| fibonacciI | 62 | 10 | **55** | 195 | ✔ |
| primo | 73 | 7 | **1** | 76 | ✔ |
| maiorArray | 77 | 10, 40, 20, 30 | **40** | 167 | ✔ usa `>` (B-01) |
| buscaArray | 80 | busca 30 (vetor fixo `{10,20,30,40,50}`) | **2** | 108 | ✔ |
| potencia | 49 | 2, 10 | **1024** | 167 | ✔ |

460 instruções no total, contando o `HALT` final de cada programa. Medido em 2026-10-12, com os
`.bin` conferidos byte a byte contra uma recompilação de `entradas/`. Os ciclos são de 2026-11-03,
depois do I/O por borda do botão: cada `INPUT`/`OUTPUT` passou a custar 2 ciclos em vez de 1, e a
coluna subiu exatamente em (inputs + outputs) — saídas, pcs, registradores e RAM idênticos.

**Pelo SO do Marco 3** (`so.bin`, 376 instruções; medido em 2026-12-08). As saídas incluem o eco dos
`input()` do menu (B-28):

| Execução | Entradas | Saídas | Ciclos |
|---|---|---|---|
| `so areaTriangulo` | 0 1 0, 6 4 | 0 1 0 6 4 **12** | 1087 |
| `so potencia` | 0 1 0, 2 10 | 0 1 0 2 10 **1024** | 2291 |
| `so maiorArray` | 0 1 0, 10 40 20 30 | 0 1 0 10 40 20 30 **40** | 3280 |
| `menu`, preempção, `contador` + `factorial` + `fibonacciI` | 1 3 3 5 7, 5 10 | 1 3 3 5 7 5 10 **5 4 3 2 1 120 55** | 25500 (11 preempções, quantum 32) |

Fora do `todos`, também conferidos: o mesmo `menu` sem preempção (modo 0: um programa depois do
outro, 5906 ciclos) e escolhas inválidas (`menu 0 2 12 3 3 1`: o 12 e o 3 repetido são ignorados e
a pergunta se repete; roda o 1 e o 3, na ordem dos slots).

**Casos de borda também conferidos** (fora do `todos`): `factorial` 1 e 6 → 1, 720 · `fibonacciI`
1 e 2 → 1, 1 · `primo` 1, 2, 9, 25 → 0, 1, 0, 0 · `buscaArray` 10, 50, 35 → 0, 4, 99 (ausente) ·
`potencia` 3 0, 5 3, 1 7, 10 3, 0 5 → 1, 125, 1, 1000, 0 · `maiorArray` com o maior no início, no fim e todos iguais → certo.

**Limites desta validação:** só valores pequenos e positivos — o display mostra 4 dígitos (H-14) e a
comparação é sem sinal (H-05). O `sort` (154 instruções) saiu do corpus em 2026-10-12 porque não
cabia na área de usuário prevista no `PLANO-SO.md`; entrou o `potencia` (49).

Observações que **não são bugs de hardware**:

- **Todo `input()` também imprime o valor lido.** Sai do compilador (`assembler.c:500-501` emite um
  `OUTPUT` depois de cada `INPUT`) — é o B-28 do `../Compiladores/BUGS.md`, e aparece como as
  primeiras saídas de cada programa acima.

**Nunca validado em hardware real por este trabalho** — não há Quartus nesta máquina. Os `.sof` em
`10_progs/` e
`../Compiladores/sofs/` (`GCD`, `GCDF`, `Sort10`) são bitstreams de execuções anteriores na placa.

---

## 8.1 Para onde o projeto está indo

Há um **sistema operacional** em construção sobre este processador: SO na parte baixa da memória de
instruções, programas carregados de um HD para a parte alta, primeiro sem preempção e depois com.
Isso traz mecanismos novos (banco de registradores por modo, `HALT` como trap, `EPC`, timer) e muda
o significado de coisas que já existem — o `HALT`, por exemplo, passa a devolver o controle ao SO.

**Ver `PLANO-SO.md`** antes de mexer em `ProgramCounter.v`, `Registradores.v`, `CPU.v` ou na
semântica do `HALT`. Várias decisões lá foram tomadas por causa da preempção e parecem arbitrárias
fora desse contexto.

---

## 9. Bugs conhecidos

Ver **`BUGS.md`**, com a separação entre o que foi **confirmado executando** e o que é leitura de
código. Os três que mais importam: H-05 (comparação sem sinal), H-06 (só `BEQ` desvia), H-07
(endereço de RAM truncado sem aviso).

**Corrigidos:** H-03 + H-04 (`HALT` emitido e parando de verdade) e H-10 (HI/LO removidos).

---

## 9.1 Manter a documentação em dia

**Toda mudança no projeto atualiza os `.md` afetados na mesma tarefa**, aqui e em `../Compiladores`.
Estes arquivos são o mapa do projeto; documentação desatualizada engana mais do que nenhuma. Ao
terminar uma mudança, confira:

- **`BUGS.md`** (deste repo e do compilador): marcar corrigido/parcial, atualizar `arquivo:linha`,
  o resumo do topo e a ordem de correção. Bug novo encontrado → item novo com repro.
- **`CLAUDE.md`** (os dois): §8 Estado real, contagens (instruções, programas, opcodes), tabela de
  opcodes e exemplos que citem arquivos.
- **`PLANO-SO.md`**: itens feitos, pendências que bloqueiam, números de tamanho.
- **`sim/run.sh`**: a lista do `todos` precisa bater com `../Compiladores/entradas/`.
- Números citados nos docs (instruções, ciclos, saídas) vêm de execução real, não de estimativa.

---

## 10. Lixo do repositório

**Arquivos de 0 byte**, commitados vazios em `3b5927d` e nunca preenchidos — não procure conteúdo
neles: `analise_codigo.md`, `teste_jr.md`, `test_jr.v`, `test_ula_eq.v`, `MUX_8bits.v`.

**`UnidadeProcessamento.v` — morto e quebrado.** Não é instanciado por `CPU.v`, mas **está no
`.qsf`** (linha 181), então o Quartus ainda o analisa. Passa 13 argumentos para um módulo de 14
portas, com endereços de leitura e escrita trocados, e liga um `output reg` a uma saída de instância
(ilegal). Não elabora. Mantenha-o fora de qualquer lista de fontes.

**Nunca instanciados:** `ExtensorBit.v` (só a versão de 14 bits é usada).

**Problemas do `.qsf`:** `ExtensorBit14.v` não está listado, apesar de `CPU.v:155` instanciá-lo —
compila só porque o Quartus descobre `<entidade>.v` no diretório. E `single_port_rom_init.txt` é
referenciado (linha 190, como `AHDL_FILE`!) mas não existe — resquício do template.

**Portas de depuração com 8 bits:** `addrrom` e `addrpc` (LEDs no `.qsf`) continuam com 8 bits
depois da IRAM de 10 bits: mostram só os bits baixos do PC (`addr_read_rom[7:0]`, `JalAddress[7:0]`),
para não mexer na pinagem. A saída `teste` (LEDR17, `PIN_H15`) mostra o `esperando_io` desde
2026-12-06 (antes, o `controleJump`). Os outros LEDs livres estão presos ao barramento `ZERO`.

**Descartável:** `*.vwf` (14 waveforms do simulador antigo do Quartus), `*.qar`/`*.qarlog`
(3 arquivos de backup), `*.rpt`, `DivFreq.v.bak`, `test.txt.bak`, `qar_info.json`.

---

## 11. Armadilhas ao editar

1. **As instâncias em `CPU.v` são posicionais** (exceto o `Timer` e o `LCD`, ligados por nome). Reordenar portas
   de um módulo não gera erro, só um design silenciosamente errado. Ao mexer numa lista de portas,
   revise `CPU.v`. Módulo novo: ligue por nome. Renomear uma porta (como `enable` → `eh_io`) não afeta
   as ligações posicionais, mas confira o `sim/tb_cpu.v`, que lê sinais internos por hierarquia
   (`dut.pc_inst.proximo`, `dut.timer`...).
2. **Larguras não batem em 8 pontos e o Icarus/Quartus preenche ou trunca calado** — inclusive o
   endereço de RAM de 32→6 bits (`ende_ram`, `CPU.v:190-198`) e `2'b00` atribuído a um `reg` de 1 bit
   (`Controle.v:387`). Compile com `-Wall` e leia os avisos antes de assumir que é ruído.
3. **`reset` só zera o PC; não inibe o datapath.** Enquanto estiver ativo, a instrução 0 é
   re-executada a cada ciclo. Hoje é inofensivo só porque o preâmbulo do compilador é
   `ADDI $sp,$sp,0`. Não alongue o pulso de reset do testbench.
4. **Ao acrescentar um opcode**, replique o bloco inteiro de 16 atribuições. O `default` não é rede
   de segurança: ele deixa tudo em `X`. E confira contra `../Compiladores/binario.c`.
5. **Memória com índice decrescente (`[N-1:0]`) e `$readmemb` é ambígua** entre padrões: a regra
   antiga carrega a primeira linha no índice da esquerda (o 255), a de 1364-2005 no menor endereço.
   Por isso `IRAM.v` e `HD.v` declaram `[0:N-1]`, que dá o mesmo resultado nas duas — mantenha assim.
   A ROM antiga era `[255:0]` e funcionava porque Icarus e Quartus 19.1 Lite seguem 1364-2005
   (conferido no `.mif` que o Quartus gerou dela, `db/ProcessadorMIPS.ram0_ROMSinglePort_*.hdl.mif`).
   Ao sintetizar a IRAM, confira o `.mif` novo (`ram0_IRAM_*`) do mesmo jeito: linha 1 do `test.txt`
   no endereço 0.
6. **`brancher.v` e `ProgramCounter.v` recalculam a mesma condição** de desvio. Mudar uma sem a outra
   quebra os desvios de forma difícil de rastrear. No `ProgramCounter`, a condição fica no bloco
   `proximo` (`branch && out1ULA`).
7. **Fim de linha misturado no working copy.** A maioria dos `.md` e `.v` está em CRLF, mas não
   todos (o `ProgramCounter.v` é LF); o git normaliza para LF no commit (`core.autocrlf=true`).
   `sed -i` no Git Bash grava LF: confira com `file` antes e devolva o formato original. Prefira o
   Edit, que preserva. Os `.sh` são sempre LF (`.gitattributes`), porque o bash do WSL não aceita CRLF.
