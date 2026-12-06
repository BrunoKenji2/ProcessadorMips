#!/usr/bin/env python3
"""Gera lhd_swi.bin: teste das instrucoes LHD e SWI montado a mao.

    python sim/probes/lhd_swi.py
    bash sim/run.sh sim/probes/lhd_swi.bin

Faz a mao o que o SO vai fazer (PLANO-SO.md, Marco 2), com o hd.txt padrao
(programas.txt: slot 0 = areaTriangulo, slot 1 = imprime21, slot 9 = maiorArray):

  1. LHD do tamanho de tres slots -> OUTPUT 19, 6 e 77 (o 77 esta em 1152,
     acima de 1023: confere os 11 bits de endereco do HD).
  2. Copia o imprime21 (hd[129..134]) para iram[128..133] com LHD + SWI,
     somando 128 no unico salto dele (o J da posicao 2) antes de gravar.
  3. J 128 -> o imprime21 relocado roda na area de usuario: OUTPUT 21 e HALT
     em pc=133.

Saida esperada: 19, 6, 77, 21; HALT em pc=133; nenhuma palavra escrita na RAM
de dados (o SWI nao pode vazar para ela).
"""

from pathlib import Path

LHD, SWI = 0b001001, 0b001010
ADDI, OUTPUT, J = 0b001111, 0b100000, 0b011100


def tipo_i(op, rs, rt, imm):
    assert 0 <= imm < 8192, "imediato acima de 8191 vira negativo (B-13)"
    return (op << 26) | (rs << 20) | (rt << 14) | imm


def output(rs):
    return (OUTPUT << 26) | (rs << 20)


def salto(alvo):
    return (J << 26) | alvo


prog = [
    tipo_i(ADDI, 0, 1, 0),          # r1 = 0 (base dos enderecos)
    tipo_i(LHD, 1, 2, 0),           # r2 = hd[0]    = 19 (tamanho do slot 0)
    output(2),
    tipo_i(LHD, 1, 3, 128),         # r3 = hd[128]  = 6  (tamanho do slot 1)
    output(3),
    tipo_i(LHD, 1, 5, 1152),        # r5 = hd[1152] = 77 (slot 9, acima de 1023)
    output(5),
]
for k in range(6):                  # copia o imprime21, 6 instrucoes
    prog.append(tipo_i(LHD, 1, 4, 129 + k))        # r4 = hd[129+k]
    if k == 2:                                     # o J 3 do imprime21
        prog.append(tipo_i(ADDI, 4, 4, 128))       # -> J 131
    prog.append(tipo_i(SWI, 1, 4, 128 + k))        # iram[128+k] = r4
prog.append(salto(128))

assert len(prog) < 128, "o teste tem de caber abaixo da area de usuario"

saida = Path(__file__).with_suffix(".bin")
saida.write_text("".join(f"{w:032b}\n" for w in prog), encoding="ascii", newline="\n")
print(f"{saida}: {len(prog)} instrucoes")
