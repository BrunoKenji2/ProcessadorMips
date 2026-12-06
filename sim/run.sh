#!/usr/bin/env bash
# Compila o ProcessadorMIPS com Icarus Verilog e roda um binario do compilador C-.
#
#   ./sim/run.sh <programa> [valores de input...]
#   ./sim/run.sh areaTriangulo 6 4
#   ./sim/run.sh todos                 # roda a bateria inteira
#   ./sim/run.sh sim/probes/lhd_swi.bin  # um .bin qualquer, por caminho
#   ./sim/run.sh so areaTriangulo 6 4  # o SO carrega o programa do HD, roda e recebe o controle de volta
#   ./sim/run.sh menu 0 6 4  5 5        # o SO em laco: escolha 0 (areaTriangulo 6 4), escolha 5 (factorial 5)
#   ./sim/run.sh nucleo sim/probes/contexto.bin  # um .bin rodando COMO SO (cpu_so.vvp, hd.txt da raiz)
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
  MUX.v MUX2.v MUX8.v OutputMod.v ProgramCounter.v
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
# pelo gera_hd.py. O so.txt e o menu (PLANO-SO.md, item 16): a primeira entrada e
# a escolha, 0; depois vem as do programa. +fim_entradas encerra quando o SO
# volta a pedir uma escolha que nao esta na lista.
# Roda no cpu_so.vvp: o SO usa o banco de registradores alto, regs[32..63], e o
# programa em [896..] fica com regs[0..31] (item 4a).
roda_so() {
  local prog="$1"; shift
  local hd="$BUILD/hd_so_$(basename "$prog" .bin).txt"
  mkdir -p "$BUILD"
  python3 "$RAIZ/gera_hd.py" -o "$hd" "$prog" > /dev/null || { echo "!! gera_hd.py falhou para $prog"; return 1; }
  FIM=1 executa "so+$(basename "$prog" .bin)" "$BINS/so.bin" "$hd" cpu_so.vvp 0 "$@"
}

# O menu: o HD de programas.txt (slots 0..9) e uma lista de escolhas e entradas,
# por exemplo `menu 0 6 4  5 5` = areaTriangulo(6, 4), depois factorial(5).
roda_menu() {
  local hd="$BUILD/hd_menu.txt"
  mkdir -p "$BUILD"
  python3 "$RAIZ/gera_hd.py" -o "$hd" > /dev/null || { echo "!! gera_hd.py falhou"; return 1; }
  # cada carga custa ~35 ciclos por instrucao copiada: o teto padrao (20000) e pouco
  MAXCICLOS=$(( MAXCICLOS < 200000 ? 200000 : MAXCICLOS )) FIM=1 executa "menu" "$BINS/so.bin" "$hd" cpu_so.vvp "$@"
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

  echo "=============================================================="
  echo "  $prog   ($(wc -l < "$dir/test.txt") instrucoes)   entradas: ${*:-nenhuma}"
  echo "=============================================================="
  ( cd "$dir" && vvp "$BUILD/$vvp" +maxciclos="$MAXCICLOS" ${VERBOSE:+ +verbose} ${FIM:+ +fim_entradas} )
  echo
}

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
elif [ "${1:-}" = "menu" ]; then
  shift
  roda_menu "$@"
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
