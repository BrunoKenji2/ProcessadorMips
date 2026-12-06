#!/usr/bin/env python3
"""Gera contexto.bin: teste do bit 5 do banco e da instrucao SECAO, montado a mao.

    python sim/probes/contexto.py
    bash sim/run.sh nucleo sim/probes/contexto.bin

Roda COMO SO (cpu_so.vvp, LIMITE_USUARIO=896). No SO, os numeros de registrador
0..31 sao os do SO (regs[32..63]) e 32..63 os do programa (regs[0..31]) -- e o
que salvaContexto/restauraContexto vao usar (PLANO-SO.md, Marco 3).

  1. O SO escreve 11, 22, 33 nos registradores 1, 30 ($sp) e 31 ($ra) do
     programa (numeros 33, 62, 63), salva os tres no contexto da secao 1
     (192 + r) com SW, zera os tres, OUTPUT do registrador 1 -> 0, restaura
     com LW e mostra -> 11, 22, 33. OUTPUT do registrador 1 do SO -> 5
     (intocado).
  2. SECAO 3 e JAL 896: o programa escreve 77 no endereco 5 da RAM dele e 55
     no registrador "34" -- no programa o bit 5 e ignorado, entao cai no
     registrador 2 dele, nao no do SO. HALT volta ao SO, que le
     RAM[3*128+5] -> 77, RAM[128+5] -> 0 (a secao 1 nao foi tocada), o
     registrador 1 do programa -> 77, o 2 do SO -> 192 e o 2 do programa -> 55.

Saida esperada: 0, 11, 22, 33, 5, 77, 0, 77, 192, 55; HALT do programa em
pc=899 volta ao SO, e o SO para no proprio HALT.
"""

from pathlib import Path

ADDI, LW, SW = 0b001111, 0b011001, 0b011010
OUTPUT, JAL, HALT, SECAO = 0b100000, 0b011101, 0b011110, 0b100111
LIMITE = 896                        # area de usuario (CPU.v, LIMITE_USUARIO)
PROG = 32                           # no SO, registrador r do programa = 32 + r


def tipo_i(op, rs, rt, imm):
    assert 0 <= imm < 8192, "imediato acima de 8191 vira negativo (B-13)"
    return (op << 26) | (rs << 20) | (rt << 14) | imm


def so_rs(op, rs):
    return (op << 26) | (rs << 20)


so = [
    tipo_i(ADDI, 0, 1, 5),                  # SO r1 = 5
    tipo_i(ADDI, PROG, PROG + 1, 11),       # prog r1  = 11
    tipo_i(ADDI, PROG, PROG + 30, 22),      # prog $sp = 22
    tipo_i(ADDI, PROG, PROG + 31, 33),      # prog $ra = 33
    tipo_i(ADDI, 0, 2, 192),                # SO r2 = 192, contexto da secao 1
]
for r in (1, 30, 31):
    so.append(tipo_i(SW, 2, PROG + r, r))   # RAM[192 + r] = prog r
for r in (1, 30, 31):
    so.append(tipo_i(ADDI, PROG, PROG + r, 0))   # prog r = 0
so.append(so_rs(OUTPUT, PROG + 1))          # -> 0
for r in (1, 30, 31):
    so.append(tipo_i(LW, 2, PROG + r, r))   # prog r = RAM[192 + r]
for r in (1, 30, 31):
    so.append(so_rs(OUTPUT, PROG + r))      # -> 11, 22, 33
so.append(so_rs(OUTPUT, 1))                 # -> 5

so += [
    tipo_i(ADDI, 0, 3, 3),                  # SO r3 = 3
    so_rs(SECAO, 3),                        # o programa passa a usar a secao 3
    (JAL << 26) | LIMITE,                   # roda o programa; o HALT volta para a proxima
    tipo_i(LW, 0, 4, 3 * 128 + 5), so_rs(OUTPUT, 4),   # -> 77
    tipo_i(LW, 0, 4, 128 + 5),     so_rs(OUTPUT, 4),   # -> 0
    so_rs(OUTPUT, PROG + 1),                # -> 77
    so_rs(OUTPUT, 2),                       # -> 192
    so_rs(OUTPUT, PROG + 2),                # -> 55
    so_rs(HALT, 0),
]
assert len(so) < LIMITE

programa = [
    tipo_i(ADDI, 0, 1, 77),                 # r1 = 77
    tipo_i(SW, 0, 1, 5),                    # RAM[5] da secao dele = 77
    tipo_i(ADDI, 0, PROG + 2, 55),          # "34": no programa e o r2 dele
    so_rs(HALT, 0),                         # volta ao SO
]

imagem = so + [0] * (LIMITE - len(so)) + programa

saida = Path(__file__).with_suffix(".bin")
saida.write_text("".join(f"{w:032b}\n" for w in imagem), encoding="ascii", newline="\n")
print(f"{saida}: {len(so)} instrucoes do SO + {len(programa)} do programa em {LIMITE}")
