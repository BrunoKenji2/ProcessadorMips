# BUGS.md — ProcessadorMIPS

Auditoria do processador Verilog, cruzada com o compilador em `../Compiladores`.

Diferente da auditoria do compilador, **esta foi feita com execução**: o design foi simulado com
Icarus Verilog (`sim/`), rodando os 10 binários de `../Compiladores/binarios/` mais sondas
específicas. Cada item diz como foi estabelecido:

- **✔ confirmado executando** — reproduzido em simulação, com o comando e a saída
- **📖 verificado na fonte** — lido e conferido no arquivo, mas sem execução que o isole

Não foi possível validar em placa real (não há Quartus nesta máquina).

**Resumo:** 4 críticos · 6 altos · 9 médios. **Dez deles confirmados executando.**

**Corrigidos:** H-03 + H-04 (✅ `HALT` emitido pelo compilador **e** parando de verdade no hardware) ·
H-01 (✅ `DivFreq` com reset) · H-09 (✅ `JALR` salta, 2026-12-06, para o Marco 3) ·
H-10 (✅ HI/LO removidos do banco).

> **Contexto que importa:** os 10 programas do corpus atual rodam e **todos dão o resultado certo**
> (ver `CLAUDE.md` §8). Nada aqui contradiz isso. O que está listado abaixo é o que quebra assim que
> se sair do caminho exato que esses 10 programas percorrem. Citações a `gcd`, `input` e
> `inverterArray` são históricas: esses programas foram removidos de `../Compiladores/entradas/`. O
> `so.txt` citado aqui também é o antigo (com `setLcd`); o atual é o SO do Marco 3 (`PLANO-SO.md`).

---

## Críticos

### H-05 — Todas as comparações da ULA são **sem sinal** ✔

**Onde:** `ULA.v:3-5, 49-77`

```verilog
input [31:0] in1;     // sem `signed`
input [31:0] in2;
...
4'b0110: out1 = in1 < in2;    // comparacao sem sinal
```

`SLT`, `SLE`, `SLETI`, `BGT`, `BGTE`, `BLT` e `SET` tratam qualquer valor negativo como um natural
enorme: `-1` vale 4.294.967.295. Não há nada no compilador que evite negativos, e ele emite `SUBI` o
tempo todo.

**Repro ✔** — ROM montada à mão (`sim/probes/ula_bne.bin`, PCs 0-5): `r1=0`, `r2=-1`, depois
`SLT r1,r2` e `SLT r2,r1`.

```
OUTPUT[0] = 1     (0 < -1)   -- com sinal seria 0
OUTPUT[1] = 0     (-1 < 0)   -- com sinal seria 1
```

**Repro ✔ pelo lado do compilador** — `sim/probes/negativo.txt`, entradas 5 e 10:

```
OUTPUT[2] = -5    d = a-b, armazenado certo em complemento de dois
OUTPUT[3] = 0     d < 0   -- deveria ser 1
OUTPUT[4] = 0     d <= 0  -- deveria ser 1
```

Ou seja: o valor negativo é **guardado** corretamente, mas **comparado** errado. É o defeito mais
perigoso do projeto, porque não trava nada — só devolve resultado errado. Os 10 programas escapam por
acidente: nenhum deles compara um intermediário negativo.

**Correção:** declarar `input signed [31:0] in1, in2` e usar `$signed()` nas comparações. Isso muda o
comportamento de qualquer programa que dependa da semântica atual — mas nenhum dos 11 depende.

---

### H-03 — Sem `HALT`, o programa **reinicia para sempre** ✔ — ✅ **CORRIGIDO**

> **Fechado dos dois lados.**
>
> - *Compilador:* `../Compiladores/assembler.c` emite `HALT` no fim do `main` e `binario.c` codifica
>   o opcode `011110`. Binários regenerados: 652 → 662 instruções.
> - *Hardware:* **H-04** corrigido — o `HALT` segura o PC incondicionalmente.
>
> O programa agora encerra de verdade, na simulação e na placa. `sim/run.sh todos`: 10/10 terminando
> por `FIM: HALT`, com saídas e ciclos idênticos aos originais.

O registro original, para contexto:

**Onde:** `ProgramCounter.v:37`, `ROMSinglePort.v:13`, e a ausência de `HALT` em
`../Compiladores/assembler.c`

O compilador nunca emite `HALT` (confirmado: o opcode `011110` não aparece em nenhuma das 652 linhas
de `binarios/*.bin`), e `main` não recebe epílogo. Terminado o programa, o PC continua avançando. As
palavras não escritas da ROM valem `32'b0`, que decodifica como `ADD $0,$0,$0` — um NOP inofensivo —
até o PC de 8 bits estourar em 255, **voltar a 0 e reexecutar o programa inteiro**.

**Repro ✔** — `areaTriangulo.bin` completado com zeros até as 256 palavras (como o Quartus faz):

```
OUTPUT[0] = 6    (pc=8,  ciclo 11)      <- 1a execucao
OUTPUT[2] = 12   (pc=17, ciclo 20)
OUTPUT[3] = 0    (pc=8,  ciclo 267)     <- reinicio
OUTPUT[5] = 0    (pc=17, ciclo 276)
OUTPUT[8] = 0    (pc=17, ciclo 532)     <- e de novo, a cada ~256 ciclos
```

Na placa isso aparece como o resultado piscando de volta indefinidamente. Em simulação pura é pior:
a ROM não inicializada é `X`, o decodificador cai no `default` e todos os sinais viram `X`.

**Correção:** emitir `HALT` no fim de `main` no compilador. O opcode `011110` já existe no hardware —
mas leia H-04 antes, porque ele não faz o que o nome promete.

---

### H-06 — Só `BEQ` desvia; `BNE`, `BGT`, `BGTE` e `BLT` nunca ✔

**Onde:** `Controle.v:411, 429, 447, 465`

Os quatro são decodificados, recebem o código de ULA correto (`BNE` usa `4'b1101` = `!=`), e então
fixam `controleBranch = 1'b0` como última atribuição do bloco. `BEQ` (`Controle.v:393`) é o único com
`controleBranch = 1'b1`.

**Repro ✔** — `sim/probes/ula_bne.bin`, PCs 6-8: `r5=7`, depois `BNE r1,r2` (com `r1=0`, `r2=-1`,
portanto diferentes) apontando para além do `OUTPUT`. Se o desvio funcionasse, o `OUTPUT` seria
pulado:

```
OUTPUT[2] = 7     -- o BNE nao desviou
```

~~Combina com o B-01 do `../Compiladores/BUGS.md`: corrigir só o lado do compilador não resolve.~~
**Deixou de bloquear:** o B-01 foi corrigido no compilador sem usar estes desvios — `>`, `>=` e `!=`
viram `SLT`/`SLET`/`SET` num registrador seguido de `BEQ`, o único desvio que funciona. O H-06
continua sendo bug (as instruções existem e não desviam), mas nada no compilador depende dele hoje.

**Correção:** `controleBranch = 1'b1` nos quatro blocos.

---

### H-07 — Endereço de RAM truncado de 32 para 6 bits, sem aviso 📖

> **2026-11-03, item 9 do `PLANO-SO.md`:** o corte em 6 bits virou **explícito e intencional** no
> `ende_ram` (`CPU.v:190-198`): em modo programa, `seção * 128 + endereço[5:0]`; sem área de usuário,
> só `endereço[5:0]`. É ele que mantém o programa dentro dos próprios 64 e fora do contexto.
> Continua valendo o resto deste item: um endereço ≥ 64 do programa alia para `endereco % 64` sem
> aviso, e a colisão pilha × globais não é verificada. O registro original segue abaixo.

**Onde:** `CPU.v:176-198` (antes do item 9, o `out32ULA` ia direto para a porta de 6 bits)

```verilog
RAMDualPortDualClock ram_inst(rt, out32ULA, out32ULA, controleMemWrite, clk, outram);
//                                ^^^^^^^^^  ^^^^^^^^^  resultado de 32 bits em portas de 6 bits
```

O Icarus avisa (`Pruning 26 high bits of the expression`) e o Quartus faz o mesmo em silêncio.
Qualquer endereço ≥ 64 **alia** para `endereco % 64` em vez de falhar.

Isso se soma ao mapa de memória do compilador: globais descendo de 63, pilha subindo de 0, na mesma
RAM de 64 palavras, sem verificação de encontro dos dois lados.

**Medido ✔ nos 10 programas:** `$sp` nunca passou de 4 e no máximo 24 palavras foram escritas — folga
confortável. O risco é real mas não dispara neste corpus.

**Correção:** no mínimo, um `assert`/aviso de síntese. Idealmente, verificação de limite no
compilador, que é quem sabe quanto alocou.

---

## Altos

### H-01 — `DivFreq.counter` nunca é resetado: sem clock em simulação ✔ — ✅ **CORRIGIDO**

> **Corrigido em 2026-11-03**, junto com o clock de ~5 kHz: `reg [26:0] counter = 27'd0;`. O
> testbench continua forçando o 0 (inofensivo). O `FREQ` passou de 10.000.000 (~5 Hz) para 10000
> (~5 kHz); o `clock_div` continua sendo pulso, não onda quadrada. Em 2026-12-06 foi para 999999
> (50 Hz), para a troca de contexto ser visível na placa.

**Onde:** `DivFreq.v:8, 12`

```verilog
reg [26:0] counter;              // sem valor inicial
always @(posedge clock)
  if (counter == FREQ) ...       // X == FREQ nunca casa
```

Em simulação `counter` nasce `X`, a comparação nunca é verdadeira e `clock_div` fica preso — **a CPU
inteira nunca recebe borda de clock**. Na placa funciona porque o Cyclone IV liga com os registradores
zerados.

**Repro ✔:** `sim/tb_cpu.v` precisa forçar `dut.DivFreq_inst.counter = 0` no `initial`; sem essa
linha nenhum programa avança um ciclo.

Dois problemas no mesmo módulo: `clock_div` é um **pulso de 1 ciclo** a cada `FREQ+1`, não uma onda
quadrada; e `FREQ = 10.000.000` torna a simulação inviável sem sobrescrever o parâmetro.

**Correção:** `reg [26:0] counter = 0;` (ou uma entrada de reset).

---

### H-02 — Banco de registradores sem reset; `$zero` não é hardwired ✔

**Onde:** `Registradores.v:15`

`reg[31:0] regs [63:0]` não tem reset. `regs[0]` — o `$zero` que o compilador usa em quase toda
instrução — é um registrador comum. Na placa liga em 0; em simulação é `X` e contamina todo o
datapath.

**Repro ✔:** `sim/tb_cpu.v` zera os 64 registradores no `initial`; sem isso a simulação produz `X`.

**Correção:** hardwire real — ignorar escritas em `regs[0]` e devolver 0 constante na leitura.

**Não é necessária por enquanto (2026-11-03):** a única parte que importa é o valor inicial; depois
dele, nada grava no `$zero`. O alocador do compilador só gera nomes `$tN`, que o enum de
`assembler.h` desloca para 1.., e o `$zero` só aparece escrito à mão no `assembler.c`, sempre como
operando lido (`SW`, `BEQ`) ou campo ignorado (`JR`, `HALT`). No hardware, o `rTD = 11` que
selecionaria o registrador 0 como destino não é usado por nenhum opcode. Com o banco por modo (item
4a do `PLANO-SO.md`) o mesmo vale para o `regs[32]`, o `$zero` do SO. Se o hardwire vier, a condição
é `endereco[4:0] == 0`, para cobrir os dois bancos.

---

### H-04 — `HALT` reinicia o programa quando o botão está pressionado ✔ — ✅ **CORRIGIDO**

> **Corrigido.** O `if (!button) pc <= 8'b0;` saiu de `ProgramCounter.v`; o `HALT` agora segura o PC
> incondicionalmente (`pc <= pc`). Junto com o H-03 (compilador emitindo `HALT`), o programa
> **encerra de verdade** — inclusive na placa.
>
> **Repro ✔ da correção** — `areaTriangulo`, testbench com o detector de `halt` desativado para
> observar o PC cru, botão no padrão (pressionado):
>
> ```
> ANTES                                  DEPOIS
> [20] pc= 18  op=011110   HALT          [20] pc= 18  op=011110   HALT
> [21] pc=  0  op=001111   <- reiniciou  [21] pc= 18  op=011110   <- congelou
> [22] pc=  1                            [22] pc= 18
> ...                                    [23] pc= 18
> OUTPUT[5] = 0  <- 2a passada, lixo     (para sempre)
> ```
>
> Repare no `OUTPUT[5] = 0`: na segunda passada as entradas já tinham sido consumidas, então o
> programa reimprimia lixo. Era esse o sintoma de "não para e estoura".
>
> **Suíte:** 10/10 terminando por `HALT`, saídas e ciclos idênticos.
>
> No marco do SO este mesmo ponto virou o **trap** (item 4b, 2026-11-03): em modo usuário, em vez
> de segurar, o `HALT` salta para o `$ra` do SO (`regs[63]`). Ver `PLANO-SO.md`.

**Onde:** `ProgramCounter.v:23-27`

```verilog
else if (halt)
begin
  if ((!button))
    pc <= 8'b0;      // reinicia, nao para
end
```

`button` é o KEY0 da DE2-115, **ativo-baixo**. Com a tecla **solta** (`button=1`) o `HALT` de fato
segura o PC. Com a tecla **pressionada** (`button=0`) ele **zera o PC**, reiniciando o programa.

**Repro ✔** — programa de 3 palavras (`ADDI r1,5` / `HALT` / `OUTPUT r1`), traço do PC:

```
botao SOLTO (button=1)          botao PRESSIONADO (button=0)
[  4] pc=1  op=011110           [  4] pc=1  op=011110
[  5] pc=1  op=011110           [  5] pc=0  op=001111    <- reiniciou
[  6] pc=1  op=011110           [  6] pc=1  op=011110
      travado em HALT ✔               oscilando 0<->1
```

Como o usuário aperta a tecla para avançar o I/O, é fácil cair no modo errado. Vale corrigir **antes**
de resolver H-03, senão o `HALT` recém-emitido reinicia o programa em vez de encerrá-lo.

**Correção:** remover o `if (!button)` — `HALT` deve segurar o PC incondicionalmente.

---

### H-08 — `RAMDualPortDualClock.v` não é Verilog-2001 válido ✔

**Onde:** `RAMDualPortDualClock.v:22-27`

```verilog
initial
begin
    integer i;                     // declaracao em bloco sem nome
    for (i = 0; ...)
```

Declarar variável em `begin/end` anônimo exige SystemVerilog.

**Repro ✔:** `iverilog -g2005` **recusa o design inteiro** —
`error: Variable declaration in unnamed block requires SystemVerilog`. Por isso `sim/run.sh` usa
`-g2012`. Algumas versões do Quartus também rejeitam.

**Correção:** nomear o bloco (`begin : init_ram`) ou tirar a declaração para fora.

---

### H-09 — `JALR` não salta 📖 — ✅ **CORRIGIDO**

> **Corrigido em 2026-12-06**, para o Marco 3 (o SO retoma o programa no `EPC`, um endereço em
> registrador, e precisa gravar o próprio `$ra`): `controleJump = 1'b1`, `controleRegInput = 101`
> (o `JalAddress`) e `rTD = 10` (o `$ra`, 31). Agora é um `JAL` com destino no `rs`. Testado pelos
> `sim/probes/preempcao_q*.bin`, em que o SO salta para o programa só com `JALR`.

**Onde:** `Controle.v:277`

O opcode `001101` assere `controleJumpReg = 1'b1` e `controleWriteRegs = 1'b1`, mas
**`controleJump = 1'b0`**. Resultado: escreve a saída (indefinida, `controleULA = 4'bXXXX`) da ULA em
`rd` e segue para `pc+1`. O compilador não o emite; latente.

**Correção:** `controleJump = 1'b1`.

---

### H-10 — `MFHI` e `MFLO` sempre devolvem lixo 📖 — ✅ **RESOLVIDO POR REMOÇÃO**

> **HI/LO saíram do banco de registradores.** Em vez de fazer o caminho de 64 bits funcionar, o
> mecanismo morto foi retirado: o `if(hilo)` de `Registradores.v` sumiu, junto com as portas
> `dados_escrita_64`, `hilo`, `hi`, `lo` e a `readRegs` (que nunca foi usada). `regs[62]` e `regs[63]`
> passaram a ser registradores comuns.
>
> **Por que remover em vez de consertar:** os dois eram inutilizáveis *e* uma armadilha. O plano do
> SO usa o banco alto (32–63) para o kernel, o que colocaria `$sp` e `$ra` exatamente em 62 e 63 —
> e ligar o caminho de 64 bits no futuro os destruiria a cada `MULT`/`DIV`.
>
> **Validado:** as 61 saídas dos 10 programas são idênticas ciclo a ciclo, antes e depois.
>
> **Ficou livre:** as entradas G e H do `MUX8` e os opcodes `001001`/`001010` — desde 2026-11-02
> usados pelo `LHD`/`SWI` (G = saída do HD; H continua livre).
>
> `MULT` e `DIV` seguem entregando só 32 bits, sem resto — o que era verdade antes e continua sendo.
> O compilador nunca dependeu disso (implementa módulo com `DIV`/`MULT`/`SUB`).

O registro original, para contexto:

**Onde (na época):** `ULA.v:15, 33-37, 45-48` + `Registradores.v:22-26` — trechos removidos

`regs[63]`/`regs[62]` (HI/LO) só são escritos quando `hilo` está em 1, e `hilo` vem de `sign_hilo`,
que a ULA fixa em `1'b0` na linha 15 — os caminhos de 64 bits de `MULT` e `DIV` estão comentados.

Consequência: `MULT` só entrega 32 bits (estouro perdido em silêncio) e `DIV` **não produz resto**.
`MFHI`/`MFLO` leem registradores nunca escritos.

Impacto no compilador: ele implementa o módulo (`n - n/i*i`, em `primo.txt`) com uma sequência
`DIV`/`MULT`/`SUB`, e por isso escapa.

---

## Médios

### H-11 — `default` do `Controle.v` deixa todos os sinais em `X` 📖

**Onde:** `Controle.v:798-814`

Há `default` (então não se inferem latches), mas ele atribui `1'bX` a `controleWriteRegs`,
`controleMemWrite`, `controleJump` e `controleBranch`. Um opcode não decodificado vira escrita
arbitrária em registrador e RAM, em vez de erro.

Isso está latente. O exemplo antigo, o `SETLCD` = `100110` que o compilador emitia para `setLcd`,
deixou de valer em 2026-12-08: o `100110` virou a instrução `LCD` (módulo `LCD.v`), decodificada no
`Controle.v`, e o compilador só a emite pelo builtin `mostrarLcd` (B-16 do compilador, corrigido).
Hoje o compilador não emite nenhum opcode que caia no `default`.

**Correção:** `default` neutro (tudo em 0) e, idealmente, sinalização de opcode inválido.

---

### H-12 — `OUTPUTMEM` só consegue mostrar `ram[0]` 📖

**Onde:** `Controle.v:597-613` (opcode `011111`)

Usa `controleULA = 4'b1111`, que não existe na ULA → cai no `default` → `out_32 = 0`. Como o endereço
da RAM é a saída da ULA (`ende_ram`, `CPU.v:190-198`), lê sempre a posição 0. O compilador usa `OUTPUTREG` (`100000`),
então isto é latente.

---

### H-13 — `LI` estende com zero 📖

**Onde:** `CPU.v:153` (a entrada D do `MUX8`)

`MUX8` recebe `instrucao[13:0]` cru e o simulador completa com zeros. O `ExtensorBit14`, que estende
**com sinal**, alimenta só a ULA. Então `LI` com literal negativo carrega o valor errado. O compilador
não emite `LI` (usa `ADDI $zero`), então é latente.

---

### H-14 — Displays: teto de 9999, truncamento em 14 bits, e HEX4-6 mortos ✔

**Onde:** `bcd.v:13, 18` e `OutputMod.v:29-52`

O conversor BCD itera sobre `bin[13:0]` e produz 16 bits — **quatro dígitos**. Valores acima de 9999
aparecem errados; acima de 16383 nem chegam ao conversor. `displays[4..6]` (HEX4-6) recebem valor uma
única vez na inicialização e nunca mais: ficam permanentemente apagados.

**Repro ✔:** `bash sim/run.sh factorial 8`. A CPU calcula certo; o display é que mente:

```
OUTPUT[8] = 5040    display=5040     <- ainda cabe
OUTPUT[9] = 40320   display=7552     <- 40320 & 0x3FFF = 7552
```

Ou seja: `factorial(8)` já é suficiente para a placa exibir um número errado sem nenhum sinal de
erro. `factorial(5)`, o caso testado historicamente, para em 120 e não revela nada.

---

### H-15 — O valor só aparece enquanto a instrução `OUTPUT` está travada 📖

**Onde:** `OutputMod.v:38-44`

Quando `write` (isto é, `outuse`) está em 0, os quatro dígitos são apagados. Como o `OUTPUT` só fica
ativo enquanto o PC está parado esperando o botão, **o número some assim que a tecla é apertada**.
É por isso que a operação na placa é "aperta e solta para ler cada saída".

> **Desde 2026-11-03** o I/O avança na **borda** do aperto (`ProgramCounter.v`, `aperto`), não
> enquanto a tecla está pressionada. A 5 Hz um aperto durava ~1 ciclo; a ~5 kHz dura ~1000, e
> liberaria todos os `INPUT`/`OUTPUT` seguintes de uma vez (o 2º `input` pegaria o mesmo valor das
> chaves e os outputs piscariam sem ser vistos). Agora cada aperto libera exatamente um I/O; o
> próximo espera a tecla ser solta e apertada de novo.

---

### H-16 — `reset` não inibe o datapath ✔

**Onde:** `ProgramCounter.v:51-52`

`reset` só força `pc <= 0`; não desliga `controleWriteRegs` nem `controleMemWrite`. Enquanto estiver
ativo, a instrução 0 é **executada repetidamente**, uma vez por ciclo.

**Repro ✔:** com um pulso de reset de 40 ns o traço mostra `pc=0` em dois ciclos seguidos; com o
pulso curto, uma vez só. Hoje é inofensivo apenas porque a primeira instrução emitida pelo compilador
é `ADDI $sp,$sp,0` (idempotente).

---

### H-17 — Imagens de ROM versionadas estão obsoletas ✔

**Onde:** `test.txt`, `GCD.txt`

`test.txt` (158 linhas) não corresponde a nenhum binário atual de `../Compiladores/binarios/`.
`GCD.txt` (48 linhas) é um build antigo de `gcd.bin` (51 linhas) — os alvos de jump diferiam e
faltavam três `JUMP`. Hoje o `gcd` nem existe mais em `../Compiladores/entradas/`, então o `GCD.txt`
não corresponde a programa nenhum.

**Repro ✔ (histórico):** `diff <(tr -d '\r' < ../Compiladores/binarios/gcd.bin) GCD.txt`, enquanto o
`gcd.bin` existia.

Quem carregar esses arquivos está testando uma versão antiga do compilador. **Correção:** regerar a
partir de `../Compiladores/binarios/`, ou remover do repositório.

---

### H-18 — 192 bits de saída de depuração sem pino atribuído 📖

**Onde:** `CPU.v:16-22` vs `ProcessadorMIPS.qsf`

`instruction`, `rsval`, `rdval`, `rtval`, `disp`, `writeAddr`, `ramIn`, `ramOut`, mais
`addrrom[7:6]`, `addrpc[7:6]` e `ZERO[31:21]` são saídas do top-level **sem
`set_location_assignment`**. O Fitter as coloca em pinos arbitrários da placa, e o `.qsf:60` reserva
os não usados como saída em nível baixo — o que pode acabar excitando pinos de SRAM/SDRAM/áudio da
DE2-115.

**Correção:** ou atribuir pinos, ou tirar essas portas do top-level (elas só servem para os `.vwf`).

---

### H-19 — Redundâncias e restos 📖

- **`brancher.v` recalcula a condição de desvio** que o `ProgramCounter` já avalia (`:30-36`).
  Duas fontes de verdade para a mesma decisão; alterar uma sem a outra quebra os desvios de forma
  difícil de rastrear. O `clk` de `brancher` é entrada e não é usado, e o `8'b0` do ramo `else`
  (`:17`) é valor morto.
- ~~`Registradores.v:5` declara `readRegs` e nunca a usa~~ · ~~`PrimeiroClock` morto em
  `Registradores.v:13`~~ — **removidos** junto com o HI/LO (H-10). `OutputMod.v:16` ainda tem o
  `PrimeiroClock`. O `Controle` continua calculando `controleReadRegs` para todos os opcodes e o
  valor segue descartado, agora em `CPU.v`.
- ~~**`CPU.v`**: `out64ULA` e `sign_hilo` acionados pela ULA e nunca lidos~~ · ~~**`Controle.v`**:
  `movhi`/`movlo` atribuídos em ~39 blocos e nunca lidos~~ — **removidos** em 2026-11-02 (portas de
  `ULA.v` e `Controle.v` e os argumentos na instanciação em `CPU.v`; bateria idêntica). Sobra o
  `readregs`, que não é do HI/LO: o `Controle` ainda o calcula e o `CPU.v` descarta.
- **`ULA.v:10`** — lista de sensibilidade `@(in1 or in2 or controle)` em vez de `@(*)`; falta `in3`.
  Inofensivo só porque `in3` está amarrado a `32'b0` em `CPU.v:159`.
- **Larguras desiguais em 8 instanciações** de `CPU.v` (linhas 64, 80, 82, 86, 92, 94), preenchidas
  ou truncadas em silêncio. A da linha 92 é o H-07; as demais são benignas hoje.
- **`Controle.v:387, 641, 660`** atribuem `2'b00`/`1'bX` a `reg` de 1 bit — truncado sem erro.

---

## Nota sobre "mas funciona"

Os 10 programas rodam certo, e isso não é acaso: os 20 opcodes que eles usam estão todos corretos, e
os campos batem com o datapath. O sistema foi construído e ajustado até esse caminho fechar.
(Eram 19; `HALT` entrou com a correção do H-03/H-04 e funciona.)

O que os salva dos bugs acima é o perfil do corpus, não o projeto:

- nenhum compara um valor negativo → escapa de **H-05**
- nenhum usa `>`, `>=` ou `!=` → escapa de **H-06** (e o compilador nem os gera)
- todos cabem folgadamente em 64 palavras de RAM → escapam de **H-07**
- nenhum resultado passa de 9999 → escapa de **H-14**
- nenhum usa `MFHI`/`MFLO`/`JALR`/`LI`/`OUTPUTMEM` → escapam de H-9 a H-13

Um programa novo que faça qualquer uma dessas coisas falha **em silêncio, com resultado errado** —
não com erro. É essa a diferença entre "funciona" e "está correto".

## Ordem de correção sugerida

1. **H-01** e **H-02** — sem reset, nada é simulável de forma confiável; é o que torna o resto
   depurável e testável em regressão.
2. **H-05** — comparação com sinal. É o único que produz resultado errado em programa válido.
3. ~~**H-04** e **H-03**~~ — ✅ feitos. A ordem recomendada era consertar antes de emitir; na
   prática foi o inverso, e o detector de `halt` no testbench cobriu a janela entre os dois.
4. **H-06** — não bloqueia mais nada (o B-01 do compilador saiu sem ele). Corrigir quando algum
   desvio além do `BEQ` for necessário.
5. **H-11** — `default` neutro, para que opcode desconhecido pare de virar escrita arbitrária.
6. **H-07** e **H-14** — os tetos silenciosos (RAM e display).
7. **H-17** e **H-18** — higiene de repositório e de pinagem, antes da próxima gravação na placa.
