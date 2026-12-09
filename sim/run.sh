#!/usr/bin/env bash
# Compila o ProcessadorMIPS com Icarus Verilog e roda um binario do compilador C-.
#
#   ./sim/run.sh <programa> [valores de input...]
#   ./sim/run.sh areaTriangulo 6 4
#   ./sim/run.sh todos                 # roda a bateria inteira
#   ./sim/run.sh sim/probes/lhd_swi.bin  # um .bin qualquer, por caminho
#   ./sim/run.sh so areaTriangulo 6 4  # o SO carrega o programa do HD, roda e recebe o controle de volta
#   ./sim/run.sh menu 1 2 3 5  5        # o SO do Marco 3: modo 1 (preempcao), 2 programas, slots 3 e 5,
#                                       # depois as entradas dos programas (factorial 5)
#   ./sim/run.sh nucleo sim/probes/contexto.bin  # um .bin rodando COMO SO (cpu_so.vvp, hd.txt da raiz)
#   ./sim/run.sh lcd                   # o LCD.v sozinho: as frases na tela (sim/tb_lcd.v)
#   ./sim/run.sh trocas                # o SO com 5 programas, quanta 0 32 16 7 3 1: confere cada troca de contexto
#
# O binario vem de ../Compiladores/binarios/<programa>.bin, ou do caminho dado.
# O HD.v le "hd.txt" do mesmo diretorio: o script copia o hd.txt da raiz (gerado
# pelo gera_hd.py) para cada execucao.
#
# IRAM.v le o programa de "test.txt" (parametro ARQUIVO, que o CPU.v nao muda),
# relativo ao diretorio de trabalho, entao cada execucao acontece num diretorio
# temporario proprio -- o test.txt versionado do repositorio nunca e tocado.

set -u

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BINS="$RAIZ/../Compiladores/binarios"
BUILD="${TMPDIR:-/tmp}/mipssim"
MAXCICLOS="${MAXCICLOS:-20000}"

# UnidadeProcessamento.v e legado morto e nao elabora (13 argumentos para um
# modulo de 14 portas, e um `output reg` ligado a saida de instancia).
# MUX_8bits.v, test_jr.v e test_ula_eq.v tem 0 bytes.
FONTES=(
  CPU.v Controle.v DivFreq.v ExtensorBit.v ExtensorBit14.v
  MUX.v MUX2.v MUX8.v OutputMod.v ProgramCounter.v Timer.v LCD.v
  RAMDualPortDualClock.v IRAM.v HD.v Registradores.v ULA.v
  bcd.v brancher.v seg7.v
)

compila() {
  mkdir -p "$BUILD"
  local srcs=()
  for f in "${FONTES[@]}"; do srcs+=("$RAIZ/$f"); done
  # -g2012 e obrigatorio: RAMDualPortDualClock.v:17-23 declara `integer i`
  # dentro de um bloco begin/end sem nome, o que Verilog-2001 nao permite.
  # Com -g2005 o Icarus recusa o design inteiro (ver BUGS.md: H-08).
  iverilog -g2012 -Wall -Wno-timescale -o "$BUILD/cpu.vvp" \
           "$RAIZ/sim/tb_cpu.v" "${srcs[@]}" || return 1
  # O mesmo design com area de usuario em [896..1023] (banco por modo), para o
  # modo `so`. Os programas sozinhos continuam no cpu.vvp, com LIMITE_USUARIO=0.
  # So os avisos do primeiro build aparecem: o design e o mesmo.
  iverilog -g2012 -Wall -Wno-timescale -Ptb_cpu.LIMITE_USUARIO=896 -o "$BUILD/cpu_so.vvp" \
           "$RAIZ/sim/tb_cpu.v" "${srcs[@]}" 2> /dev/null || return 1
}

roda() {
  local prog="$1"; shift
  local bin="$BINS/$prog.bin"
  if [ -f "$prog" ]; then bin="$prog"; prog="$(basename "$prog" .bin)"; fi
  executa "$prog" "$bin" "$RAIZ/hd.txt" cpu.vvp "$@"
}

# O SO (so.bin) na IRAM e o programa sozinho no slot 0 de um HD montado na hora
# pelo gera_hd.py. O so.c e o do Marco 3 (PLANO-SO.md): as tres primeiras
# entradas sao o menu, `0 1 0` (sem preempcao, 1 programa, o slot 0); depois vem
# as do programa. O SO roda uma rodada so e termina no HALT do fim do main.
# Roda no cpu_so.vvp: o SO usa o banco de registradores alto, regs[32..63], e o
# programa em [896..] fica com regs[0..31] (item 4a).
roda_so() {
  local prog="$1"; shift
  local hd="$BUILD/hd_so_$(basename "$prog" .bin).txt"
  mkdir -p "$BUILD"
  python3 "$RAIZ/gera_hd.py" -o "$hd" "$prog" > /dev/null || { echo "!! gera_hd.py falhou para $prog"; return 1; }
  TROCAS=1 FIM=1 executa "so+$(basename "$prog" .bin)" "$BINS/so.bin" "$hd" cpu_so.vvp 0 1 0 "$@"
}

# O menu: o HD de programas.txt (slots 0..9) e as entradas na ordem em que o SO
# e os programas pedem: modo (0 = um depois do outro, 1 = preempcao), quantos,
# quais slots, e as entradas dos programas na ordem em que eles as pedem. Ex.:
# `menu 1 3 3 5 7  5 10` = contador, factorial(5) e fibonacciI(10) em round-robin.
roda_menu() {
  local hd="$BUILD/hd_menu.txt"
  mkdir -p "$BUILD"
  python3 "$RAIZ/gera_hd.py" -o "$hd" > /dev/null || { echo "!! gera_hd.py falhou"; return 1; }
  # cada carga custa ~35 ciclos por instrucao copiada: o teto padrao (20000) e pouco
  MAXCICLOS=$(( MAXCICLOS < 200000 ? 200000 : MAXCICLOS )) TROCAS=1 FIM=1 executa "menu" "$BINS/so.bin" "$hd" cpu_so.vvp "$@"
}

# As trocas de contexto, a fundo: o SO real roda 5 programas (contador,
# potencia, factorial, fibonacciI, maiorArray) sem preempcao e depois com os
# quanta 32, 16, 7, 3 e 1 (+quantum=N troca o 32 do so.c; com 1, TODA instrucao
# de programa e interrompida). O verificador do tb_cpu.v (+trocas) confere
# cada volta (pc = EPC, os 32 registradores e os 64 dados da secao iguais a
# foto da interrupcao) e cada comeco (896, registradores em 0). Cada programa
# le os input() da sua fila (ENTRADAS_PROG), entao as saidas de cada um tem de
# ser as mesmas em todos os quanta.
roda_trocas() {
  local hd="$BUILD/hd_menu.txt" q modo base="" saidas
  mkdir -p "$BUILD"
  python3 "$RAIZ/gera_hd.py" -o "$hd" > /dev/null || { echo "!! gera_hd.py falhou"; return 1; }
  local fila="4:2 4:10 5:5 7:10 9:10 9:40 9:20 9:30"
  local falhas=0
  for q in ${QUANTA:-0 32 16 7 3 1}; do
    modo=1; [ "$q" = 0 ] && modo=0
    local saida
    saida=$(MAXCICLOS=${MAXCICLOS_TROCAS:-3000000} TROCAS=1 FIM=1 QUANTUM=$([ "$q" = 0 ] || echo "$q") \
            ENTRADAS_PROG="$fila" executa "trocas_q$q" "$BINS/so.bin" "$hd" cpu_so.vvp $modo 5 3 4 5 7 9)
    saidas=$(echo "$saida" | grep '^SAIDAS')
    [ -z "$base" ] && base="$saidas"
    echo "== quantum $q (modo $modo): $(echo "$saida" | grep -E '^FIM' | sed 's/ em pc.*--/ --/'), $(echo "$saida" | grep -oE 'ciclos=[0-9]+')"
    echo "$saida" | grep -E '^TROCAS|^ERRO' | head -20
    if [ "$saidas" = "$base" ] && [ -n "$saidas" ] && ! echo "$saida" | grep -q '^ERRO'; then
      echo "   saidas iguais as do modo sem preempcao: ok"
    else
      echo "   !! saidas diferentes ou erro"; falhas=$((falhas + 1))
    fi
  done
  echo "== saidas de cada programa"
  echo "$base"
  [ "$falhas" = 0 ] && echo "TROCAS OK" || echo "TROCAS FALHARAM: $falhas quanta"
}

executa() {
  local prog="$1" bin="$2" hd="$3" vvp="$4"; shift 4
  if [ ! -f "$bin" ]; then echo "!! $bin nao existe"; return 1; fi

  local dir="$BUILD/run/$prog"
  rm -rf "$dir"; mkdir -p "$dir"

  # Os .bin estao com CRLF no checkout Windows; $readmemb quer texto limpo.
  tr -d '\r' < "$bin" > "$dir/test.txt"
  tr -d '\r' < "$hd" > "$dir/hd.txt"

  : > "$dir/entradas.txt"
  for v in "$@"; do printf '%08x\n' "$v" >> "$dir/entradas.txt"; done
  # $readmemh reclama se o arquivo estiver vazio
  [ -s "$dir/entradas.txt" ] || echo "00000000" > "$dir/entradas.txt"
  # Filas de input() por programa: ENTRADAS_PROG="slot:valor slot:valor ..."
  if [ -n "${ENTRADAS_PROG:-}" ]; then
    for p in $ENTRADAS_PROG; do echo "${p%%:*} ${p##*:}"; done > "$dir/entradas_prog.txt"
  fi

  echo "=============================================================="
  echo "  $prog   ($(wc -l < "$dir/test.txt") instrucoes)   entradas: ${*:-nenhuma}"
  echo "=============================================================="
  ( cd "$dir" && vvp "$BUILD/$vvp" +maxciclos="$MAXCICLOS" ${VERBOSE:+ +verbose} ${FIM:+ +fim_entradas} \
                     ${TROCAS:+ +trocas} ${QUANTUM:+ +quantum=$QUANTUM} )
  echo
}

# O LCD.v sozinho (sim/tb_lcd.v): cada frase, e numeros de 1 a 4 digitos.
if [ "${1:-}" = "lcd" ]; then
  mkdir -p "$BUILD"
  iverilog -g2012 -Wall -Wno-timescale -o "$BUILD/lcd.vvp" \
           "$RAIZ/sim/tb_lcd.v" "$RAIZ/LCD.v" "$RAIZ/bcd.v" || exit 1
  vvp "$BUILD/lcd.vvp"
  exit $?
fi

compila || { echo "!! falha ao compilar o design"; exit 1; }

if [ "${1:-}" = "todos" ]; then
  roda areaTriangulo  6 4
  roda volume         2 3 4
  roda factorial      5
  roda fibonacciI     10
  roda primo          7
  roda buscaArray     30              # vetor fixo {10,20,30,40,50}; so a chave e lida
  roda maiorArray     10 40 20 30     # maior no meio: exercita o ">" (B-01)
  roda potencia       2 10
  # sem input(): exercitam o laco, o OUTPUT de constante (ainda 1 aperto por output) e o HALT
  roda contador
  roda imprime21
  # os mesmos programas, agora carregados e relocados pelo SO para [896..]
  roda_so areaTriangulo  6 4
  roda_so potencia       2 10
  roda_so maiorArray     10 40 20 30
  # o SO do Marco 3 com preempcao (quantum 32): tres programas em round-robin
  roda_menu 1 3  3 5 7  5 10
elif [ "${1:-}" = "menu" ]; then
  shift
  roda_menu "$@"
elif [ "${1:-}" = "trocas" ]; then
  roda_trocas
elif [ "${1:-}" = "nucleo" ]; then
  # Um .bin no lugar do so.bin: roda em modo SO (banco alto, bit 5 do banco, SECAO).
  shift
  [ $# -ge 1 ] || { echo "uso: $0 nucleo <arquivo.bin> [valores de input...]"; exit 1; }
  bin="$1"; shift
  executa "nucleo+$(basename "$bin" .bin)" "$bin" "$RAIZ/hd.txt" cpu_so.vvp "$@"
elif [ "${1:-}" = "so" ]; then
  shift
  [ $# -ge 1 ] || { echo "uso: $0 so <programa> [valores de input...]"; exit 1; }
  roda_so "$@"
else
  roda "$@"
fi
