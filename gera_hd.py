#!/usr/bin/env python3
"""Monta o hd.txt: o "HD" de onde o SO copia os programas para a IRAM.

    python gera_hd.py                          # os programas de programas.txt
    python gera_hd.py areaTriangulo volume     # so estes
    python gera_hd.py -o outro.txt prog.bin    # outro arquivo de saida

Cada programa e um nome de ../Compiladores/binarios/ (sem .bin) ou o caminho
de um .bin (uma instrucao de 32 bits por linha, como o compilador gera).

O HD e dividido em 16 slots de 128 palavras, e o programa k fica no slot k:

    HD[k*128]                   tamanho do programa (0 = slot vazio)
    HD[k*128 + 1 ...]           as instrucoes
    resto do slot               zeros

128 e o tamanho da area de usuario da IRAM [896..1023]. O SO acha o programa k
direto em k*128 (lerHD), sem diretorio. Os binarios vao como o compilador os
gerou, para a base 0: quem reloca J/JAL/BEQ em +896 e o SO, ao carregar.
"""

import sys
from pathlib import Path

PASTA = Path(__file__).resolve().parent
BINARIOS = PASTA.parent / "Compiladores" / "binarios"

PALAVRAS = 2048  # tamanho do HD (HD.v: ADDR_WIDTH = 11)
SLOT = 128       # palavras por slot (= area de usuario da IRAM)


def le_programa(nome):
    """Devolve as instrucoes do programa (texto '0'/'1' de 32 caracteres)."""
    arquivo = Path(nome)
    if not arquivo.is_file():
        arquivo = BINARIOS / f"{nome}.bin"
    if not arquivo.is_file():
        sys.exit(f"!! programa {nome!r} nao encontrado")
    return [linha.strip() for linha in arquivo.read_text().splitlines() if linha.strip()]


def main():
    args = sys.argv[1:]
    saida = PASTA / "hd.txt"
    if args[:1] == ["-o"]:
        saida, args = Path(args[1]), args[2:]

    # sem argumentos: a lista de programas.txt (um por linha, # comenta)
    nomes = args or [l.split("#")[0].strip() for l in (PASTA / "programas.txt").read_text().splitlines()]
    nomes = [n for n in nomes if n]

    if len(nomes) > PALAVRAS // SLOT:
        sys.exit(f"!! {len(nomes)} programas, mas o HD so tem {PALAVRAS // SLOT} slots")

    hd = ["0" * 32] * PALAVRAS
    for k, nome in enumerate(nomes):
        instrucoes = le_programa(nome)
        if len(instrucoes) > SLOT - 1:
            sys.exit(f"!! {nome} tem {len(instrucoes)} instrucoes; o slot comporta {SLOT - 1}")
        base = k * SLOT
        hd[base] = f"{len(instrucoes):032b}"
        hd[base + 1: base + 1 + len(instrucoes)] = instrucoes
        print(f"  slot {k}: {Path(nome).stem} ({len(instrucoes)} instrucoes, HD[{base}])")

    # "\n" mesmo no Windows: o $readmemb do HD.v nao aceita o \r
    saida.write_text("\n".join(hd) + "\n", newline="\n")
    print(f"{saida}: {len(nomes)} programa(s) em {PALAVRAS} palavras")


if __name__ == "__main__":
    main()
