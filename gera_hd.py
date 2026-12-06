#!/usr/bin/env python3
"""Monta o conteudo do HD (hd.txt) a partir dos binarios do compilador C-.

    python gera_hd.py                                 # os de programas.txt -> hd.txt
    python gera_hd.py areaTriangulo volume potencia  # so estes
    python gera_hd.py --todos                         # todos os .bin, menos o so.bin
    python gera_hd.py -o outro.txt caminho/prog.bin   # caminho explicito
    python gera_hd.py --listar hd.txt                 # inspeciona um HD pronto

Um programa pode ser um nome (procurado em ../Compiladores/binarios/<nome>.bin)
ou o caminho de um arquivo com uma palavra de 32 bits por linha.

Layout do HD -- e o contrato com o SO (lerHD) e com HD.v. Slots de tamanho
fixo (--slot, padrao 128 = tamanho da area de usuario):

    [k*S]               T = tamanho do programa k, em instrucoes (0 = slot vazio)
    [k*S+1 .. k*S+T]    as instrucoes
    [resto do slot]     zeros

Nao ha diretorio: o programa k esta sempre em k*S, e o SO acha o fim da lista
no primeiro slot com T = 0 (ou no ultimo slot, --palavras / S). Cada programa
precisa caber em S-1 instrucoes.

O arquivo sai sempre com exatamente --palavras linhas, para que nada no HD fique
em X na simulacao. --palavras tem de ser 2**ADDR_WIDTH de HD.v.

Os binarios sao copiados como estao: os alvos de J/JAL/BEQ sao absolutos e
foram gerados para base 0. Relocar para a area de usuario e outro passo.
"""

import argparse
import sys
from pathlib import Path

RAIZ = Path(__file__).resolve().parent
BINS = RAIZ.parent / "Compiladores" / "binarios"
LISTA_PADRAO = RAIZ / "programas.txt"
PALAVRAS_PADRAO = 2048  # HD.v: ADDR_WIDTH=11
SLOT_PADRAO = 128       # = area de usuario da IRAM, [896..1023] (PLANO-SO.md)

# So para o --listar: nome das instrucoes que de fato rodam (CLAUDE.md, secao 4).
OPCODES = {
    0b000000: "ADD", 0b000001: "SUB", 0b000010: "MULT", 0b000011: "DIV",
    0b001000: "SLT", 0b001100: "JR", 0b001111: "ADDI", 0b010000: "SUBI",
    0b010011: "BEQ", 0b011000: "SLE", 0b011001: "LW", 0b011010: "SW",
    0b011011: "LI", 0b011100: "J", 0b011101: "JAL", 0b011110: "HALT",
    0b100000: "OUTPUT", 0b100010: "INPUT", 0b100011: "SET",
    0b100100: "DIVI", 0b100101: "SLETI",
}


def le_palavras(caminho):
    """Le um arquivo de palavras binarias de 32 bits. Aceita CRLF e linhas vazias."""
    palavras = []
    texto = caminho.read_text(encoding="ascii")
    for n, linha in enumerate(texto.splitlines(), 1):
        linha = linha.strip()
        if not linha:
            continue
        if len(linha) != 32 or set(linha) - {"0", "1"}:
            sys.exit(f"!! {caminho}:{n}: esperado 32 caracteres 0/1, veio {linha!r}")
        palavras.append(int(linha, 2))
    return palavras


def resolve(programa):
    caminho = Path(programa)
    if caminho.is_file():
        return caminho
    caminho = BINS / f"{programa}.bin"
    if caminho.is_file():
        return caminho
    sys.exit(f"!! programa {programa!r} nao encontrado (nem como caminho, nem em {BINS})")


def le_lista(caminho):
    """Um programa por linha; ignora linhas vazias e comentarios com #."""
    nomes = []
    for linha in caminho.read_text(encoding="utf-8").splitlines():
        linha = linha.split("#", 1)[0].strip()
        if linha:
            nomes.append(linha)
    return nomes


def monta(programas, nomes, palavras, slot):
    if palavras % slot:
        sys.exit(f"!! --palavras ({palavras}) tem de ser multiplo de --slot ({slot})")
    if len(programas) > palavras // slot:
        sys.exit(f"!! {len(programas)} programas e o HD tem {palavras // slot} slots de {slot} "
                 f"(aumente --palavras e o ADDR_WIDTH de HD.v)")
    hd = [0] * palavras
    for k, (prog, nome) in enumerate(zip(programas, nomes)):
        if len(prog) > slot - 1:
            sys.exit(f"!! {nome} tem {len(prog)} instrucoes e o slot comporta {slot - 1}")
        base = k * slot
        hd[base] = len(prog)
        hd[base + 1: base + 1 + len(prog)] = prog
    return hd


def escreve(hd, saida):
    # newline="\n" mesmo no Windows: $readmemb nao quer o \r.
    with open(saida, "w", encoding="ascii", newline="\n") as f:
        for p in hd:
            f.write(f"{p:032b}\n")


def lista(hd, slot):
    slots = len(hd) // slot
    usados = 0
    for k in range(slots):
        base = k * slot
        tam = hd[base]
        if tam == 0:
            break
        corpo = hd[base + 1: base + 1 + tam]
        ultima = OPCODES.get(corpo[-1] >> 26, f"{corpo[-1] >> 26:06b}")
        print(f"  [{k}] slot em {base:4d}, {tam:3d} instrucoes "
              f"em {base + 1}..{base + tam}, ultima: {ultima}")
        usados += 1
    print(f"{len(hd)} palavras, {slots} slots de {slot}: {usados} programa(s), "
          f"{slots - usados} slot(s) livre(s)")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("programas", nargs="*", help="nomes em binarios/ ou caminhos .bin")
    ap.add_argument("--lista", default=str(LISTA_PADRAO),
                    help="arquivo com um programa por linha, usado quando nenhum e informado "
                         "(padrao: programas.txt)")
    ap.add_argument("--todos", action="store_true",
                    help="todos os .bin de binarios/, em ordem alfabetica, menos o so.bin")
    ap.add_argument("-o", "--saida", default=str(RAIZ / "hd.txt"), help="arquivo gerado (padrao: hd.txt)")
    ap.add_argument("--palavras", type=int, default=PALAVRAS_PADRAO,
                    help=f"tamanho do HD em palavras (padrao: {PALAVRAS_PADRAO})")
    ap.add_argument("--slot", type=int, default=SLOT_PADRAO,
                    help=f"tamanho de cada slot em palavras (padrao: {SLOT_PADRAO})")
    ap.add_argument("--listar", metavar="HD", help="so mostra os slots de um hd.txt existente")
    args = ap.parse_args()

    if args.listar:
        lista(le_palavras(Path(args.listar)), args.slot)
        return

    nomes = list(args.programas)
    if args.todos:
        # o so.bin e o proprio SO: vai na IRAM (test.txt), nao num slot do HD
        nomes += sorted(p.stem for p in BINS.glob("*.bin") if p.stem != "so")
    if not nomes:
        nomes = le_lista(Path(args.lista))
    if not nomes:
        ap.error(f"nenhum programa informado e {args.lista} esta vazio")

    caminhos = [resolve(p) for p in nomes]
    hd = monta([le_palavras(c) for c in caminhos], [c.stem for c in caminhos],
               args.palavras, args.slot)
    escreve(hd, args.saida)

    print(f"{args.saida}")
    for i, c in enumerate(caminhos):
        print(f"  [{i}] {c.stem}")
    lista(hd, args.slot)


if __name__ == "__main__":
    main()
