# BUGS.md — ProcessadorMIPS

Auditoria do processador Verilog, cruzada com o compilador em `../Compiladores`.

Diferente da auditoria do compilador, **esta foi feita com execução**: o design foi simulado com
Icarus Verilog (`sim/`), rodando os 10 binários de `../Compiladores/binarios/` mais sondas
específicas. Cada item diz como foi estabelecido:

- **✔ confirmado executando** — reproduzido em simulação, com o comando e a saída
- **📖 verificado na fonte** — lido e conferido no arquivo, mas sem execução que o isole

Não foi possível validar em placa real (não há Quartus nesta máquina).

**Resumo:** 4 críticos · 6 altos · 9 médios. **Dez deles confirmados executando.**

> **Contexto que importa:** os 10 programas rodam e **todos dão o resultado certo** (ver
> `CLAUDE.md` §8). Nada aqui contradiz isso. O que está listado abaixo é o que quebra assim que se
> sair do caminho exato que esses 10 programas percorrem.

---

## Críticos

### H-05 — Todas as comparações da ULA são **sem sinal** ✔

**Onde:** `ULA.v:3-5, 68-102`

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
comportamento de qualquer programa que dependa da semântica atual — mas nenhum dos 10 depende.

---

### H-03 — Sem `HALT`, o programa **reinicia para sempre** ✔ — ⚠️ **PARCIALMENTE CORRIGIDO**

> **Lado do compilador feito.** `../Compiladores/assembler.c` passa a emitir `HALT` no fim do `main`
> e `binario.c` codifica o opcode `011110`. Os 10 binários foram regenerados (652 → 662 instruções)
> e `sim/run.sh todos` termina por `FIM: HALT` com saídas e ciclos idênticos aos de antes.
>
> **Lado do hardware ainda aberto.** O `HALT` emitido só encerra de verdade quando **H-04** for
> corrigido — com o botão pressionado, `ProgramCounter.v:23-27` zera o PC e o programa reinicia
> exatamente como antes. Em simulação isso não aparece porque `sim/tb_cpu.v` ganhou um detector do
> sinal `halt` que encerra a execução antes do reinício.
>
> Ou seja: **na placa o comportamento ainda é o descrito abaixo.** O que mudou é que agora existe
> uma instrução explícita de parada para o hardware honrar.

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

**Onde:** `Controle.v:451, 471, 491, 511`

Os quatro são decodificados, recebem o código de ULA correto (`BNE` usa `4'b1101` = `!=`), e então
fixam `controleBranch = 1'b0` como última atribuição do bloco. `BEQ` (`Controle.v:414`) é o único com
`controleBranch = 1'b1`.

**Repro ✔** — `sim/probes/ula_bne.bin`, PCs 6-8: `r5=7`, depois `BNE r1,r2` (com `r1=0`, `r2=-1`,
portanto diferentes) apontando para além do `OUTPUT`. Se o desvio funcionasse, o `OUTPUT` seria
pulado:

```
OUTPUT[2] = 7     -- o BNE nao desviou
```

Combina com o B-01 do `../Compiladores/BUGS.md` (`>`, `>=` e `!=` não geram assembly): o hardware não
poderia executá-los mesmo que o compilador os gerasse. **Corrigir só o lado do compilador não
resolve** — os dois lados precisam ser arrumados juntos.

**Correção:** `controleBranch = 1'b1` nos quatro blocos.

---

### H-07 — Endereço de RAM truncado de 32 para 6 bits, sem aviso 📖

**Onde:** `CPU.v:92`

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

### H-01 — `DivFreq.counter` nunca é resetado: sem clock em simulação ✔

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

---

### H-04 — `HALT` reinicia o programa quando o botão está pressionado ✔ — 🔴 **AGORA ATIVO**

> **Mudou de latente para ativo.** Enquanto o compilador não emitia `HALT`, este bug não disparava
> em programa nenhum. Agora **todos os 10 binários terminam com `HALT`**, então ele é alcançado em
> toda execução. É o item que falta para fechar o H-03, e passou a ser o próximo da fila.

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

**Onde:** `RAMDualPortDualClock.v:17-23`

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

### H-09 — `JALR` não salta 📖

**Onde:** `Controle.v:304`

O opcode `001101` assere `controleJumpReg = 1'b1` e `controleWriteRegs = 1'b1`, mas
**`controleJump = 1'b0`**. Resultado: escreve a saída (indefinida, `controleULA = 4'bXXXX`) da ULA em
`rd` e segue para `pc+1`. O compilador não o emite; latente.

**Correção:** `controleJump = 1'b1`.

---

### H-10 — `MFHI` e `MFLO` sempre devolvem lixo 📖

**Onde:** `ULA.v:15, 33-37, 45-48` + `Registradores.v:22-26`

`regs[63]`/`regs[62]` (HI/LO) só são escritos quando `hilo` está em 1, e `hilo` vem de `sign_hilo`,
que a ULA fixa em `1'b0` na linha 15 — os caminhos de 64 bits de `MULT` e `DIV` estão comentados.

Consequência: `MULT` só entrega 32 bits (estouro perdido em silêncio) e `DIV` **não produz resto**.
`MFHI`/`MFLO` leem registradores nunca escritos.

Impacto no compilador: ele implementa o módulo (`n - n/i*i`, em `primo.txt`) com uma sequência
`DIV`/`MULT`/`SUB`, e por isso escapa.

---

## Médios

### H-11 — `default` do `Controle.v` deixa todos os sinais em `X` 📖

**Onde:** `Controle.v:799-817`

Há `default` (então não se inferem latches), mas ele atribui `1'bX` a `controleWriteRegs`,
`controleMemWrite`, `controleJump` e `controleBranch`. Um opcode não decodificado vira escrita
arbitrária em registrador e RAM, em vez de erro.

Isso é ativo hoje: o compilador emite `SETLCD` = `100110` (`entradas/so.txt`), e o hardware decodifica
no máximo `100101`. **Não há nenhuma referência a LCD neste repositório.** Ver B-16 do compilador.

**Correção:** `default` neutro (tudo em 0) e, idealmente, sinalização de opcode inválido.

---

### H-12 — `OUTPUTMEM` só consegue mostrar `ram[0]` 📖

**Onde:** `Controle.v:657-676` (opcode `011111`)

Usa `controleULA = 4'b1111`, que não existe na ULA → cai no `default` → `out_32 = 0`. Como o endereço
da RAM é a saída da ULA (`CPU.v:92`), lê sempre a posição 0. O compilador usa `OUTPUTREG` (`100000`),
então isto é latente.

---

### H-13 — `LI` estende com zero 📖

**Onde:** `CPU.v:82`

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

---

### H-16 — `reset` não inibe o datapath ✔

**Onde:** `ProgramCounter.v:28-29`

`reset` só força `pc <= 0`; não desliga `controleWriteRegs` nem `controleMemWrite`. Enquanto estiver
ativo, a instrução 0 é **executada repetidamente**, uma vez por ciclo.

**Repro ✔:** com um pulso de reset de 40 ns o traço mostra `pc=0` em dois ciclos seguidos; com o
pulso curto, uma vez só. Hoje é inofensivo apenas porque a primeira instrução emitida pelo compilador
é `ADDI $sp,$sp,0` (idempotente).

---

### H-17 — Imagens de ROM versionadas estão obsoletas ✔

**Onde:** `test.txt`, `GCD.txt`

`test.txt` (158 linhas) não corresponde a nenhum binário atual de `../Compiladores/binarios/`.
`GCD.txt` (48 linhas) é um build antigo de `gcd.bin` (51 linhas) — os alvos de jump diferem e faltam
três `JUMP`.

**Repro ✔:** `diff <(tr -d '\r' < ../Compiladores/binarios/gcd.bin) GCD.txt`.

Quem carregar esses arquivos está testando uma versão antiga do compilador. **Correção:** regerar a
partir de `../Compiladores/binarios/`, ou remover do repositório.

---

### H-18 — 192 bits de saída de depuração sem pino atribuído 📖

**Onde:** `CPU.v:13-19` vs `ProcessadorMIPS.qsf`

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
- **`Registradores.v:5`** declara `readRegs` como entrada e **nunca a usa**; o `Controle` calcula
  `controleReadRegs` para todos os 39 opcodes e o valor é descartado.
- **`Registradores.v:13`** e **`OutputMod.v:16`**: `PrimeiroClock` — no primeiro é código morto.
- **`ULA.v:13`** — lista de sensibilidade `@(in1 or in2 or controle)` em vez de `@(*)`; falta `in3`.
  Inofensivo só porque `in3` está amarrado a `32'b0` em `CPU.v:88`.
- **Larguras desiguais em 8 instanciações** de `CPU.v` (linhas 70, 80, 82, 86, 92, 94), preenchidas
  ou truncadas em silêncio. A da linha 92 é o H-07; as demais são benignas hoje.
- **`Controle.v:425, 707, 728`** atribuem `2'b00`/`1'bX` a `reg` de 1 bit — truncado sem erro.

---

## Nota sobre "mas funciona"

Os 10 programas rodam certo, e isso não é acaso: os 20 opcodes que eles usam estão todos corretos, e
os campos batem com o datapath. O sistema foi construído e ajustado até esse caminho fechar.
(Eram 19; `HALT` entrou com a correção do H-03 e é o único deles ainda quebrado — ver H-04.)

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
3. **H-04** — 🔴 **próximo da fila.** O `HALT` já é emitido (H-03 feito do lado do compilador),
   então este virou o item que falta para o programa realmente encerrar na placa. A ordem
   recomendada aqui era o inverso — emitir depois de consertar — e foi invertida na prática.
4. **H-06** — junto com o B-01 do compilador; um sem o outro não completa a linguagem.
5. **H-11** — `default` neutro, para que opcode desconhecido pare de virar escrita arbitrária.
6. **H-07** e **H-14** — os tetos silenciosos (RAM e display).
7. **H-17** e **H-18** — higiene de repositório e de pinagem, antes da próxima gravação na placa.
