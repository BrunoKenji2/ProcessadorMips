#!/usr/bin/env python3
"""Gera preempcao_q0/q1/q3/q29.bin: teste do timer, do EPC/CAUSA e do JALR, montado a mao.

    python sim/probes/preempcao.py
    bash sim/run.sh nucleo sim/probes/preempcao_q1.bin

Roda COMO SO (cpu_so.vvp). O SO define o quantum (QUANTUM), salta para o
programa com JALR e, a cada volta, le a CAUSA (MFC0 1): se foi o timer (2),
le o EPC (MFC0 0), conta a interrupcao e retoma la com JALR; se foi o HALT
(1), mostra os registradores do programa (numeros 32 + r) e o contador.

O programa (em 896) passa por todo tipo de instrucao que o timer pode
interromper: ADDI, ADD, SUBI, BEQ tomado e nao tomado, J, SW, JAL, LW, JR e
um OUTPUT esperando o botao. Soma 5+4+3+2+1 em r2, guarda na RAM e le de
volta em r4, e a sub-rotina poe 7 em r5. r9 so recebe 99 se algum salto cair
no lugar errado.

O timer conta INSTRUCOES executadas (monociclo: uma por ciclo), menos o ciclo
em que o OUTPUT espera o botao, que nao executa nada.

  q0: quantum 0 (sem preempcao)   -> 15 | 15, 15, 7, 0, 0
  q1: quantum 1 (passo a passo)   -> 15 | 15, 15, 7, 0, 29
  q3: quantum 3                   -> 15 | 15, 15, 7, 0, 9
  q29: quantum 29                 -> 15 | 15, 15, 7, 0, 1

O ultimo valor e o numero de interrupcoes do timer. No q1 sao as 29
instrucoes antes do HALT (o programa executa 30, o OUTPUT conta como uma).
O q29 confere a espera do botao: o OUTPUT e a 29a instrucao, entao o timer
so estoura quando ele COMPLETA (EPC = o HALT, 907), nunca no meio da espera.
"""

from pathlib import Path

ADDI, SUBI, ADD = 0b001111, 0b010000, 0b000000
LW, SW, BEQ = 0b011001, 0b011010, 0b010011
J, JAL, JR, JALR = 0b011100, 0b011101, 0b001100, 0b001101
OUTPUT, HALT = 0b100000, 0b011110
QUANTUM, MFC0 = 0b101000, 0b101001
LIMITE = 896                        # area de usuario (CPU.v, LIMITE_USUARIO)
PROG = 32                           # no SO, registrador r do programa = 32 + r


def tipo_i(op, rs, rt, imm):
    assert 0 <= imm < 8192, "imediato acima de 8191 vira negativo (B-13)"
    return (op << 26) | (rs << 20) | (rt << 14) | imm


def tipo_r(op, rs, rt, rd):
    return (op << 26) | (rs << 20) | (rt << 14) | (rd << 8)


def so_rs(op, rs):
    return (op << 26) | (rs << 20)


def salto(op, alvo):
    return (op << 26) | alvo


def so(quantum):
    laco, fim = 5, 11
    return [
        tipo_i(ADDI, 0, 1, quantum),        # 0  r1 = quantum
        so_rs(QUANTUM, 1),                  # 1  definirQuantum(r1)
        tipo_i(ADDI, 0, 2, LIMITE),         # 2  r2 = onde o programa continua
        tipo_i(ADDI, 0, 6, 1),              # 3  r6 = 1 (CAUSA do HALT)
        tipo_i(ADDI, 0, 5, 0),              # 4  r5 = interrupcoes
        so_rs(JALR, 2),                     # 5  laco: executar(r2)
        tipo_i(MFC0, 0, 3, 1),            # 6  r3 = CAUSA
        tipo_i(BEQ, 3, 6, fim),             # 7  HALT -> fim
        tipo_i(MFC0, 0, 2, 0),            # 8  r2 = EPC
        tipo_i(ADDI, 5, 5, 1),              # 9  r5++
        salto(J, laco),                     # 10
        so_rs(OUTPUT, PROG + 2),            # 11 fim: soma          -> 15
        so_rs(OUTPUT, PROG + 4),            # 12 lida da RAM        -> 15
        so_rs(OUTPUT, PROG + 5),            # 13 da sub-rotina      -> 7
        so_rs(OUTPUT, PROG + 9),            # 14 salto errado?      -> 0
        so_rs(OUTPUT, 5),                   # 15 interrupcoes
        so_rs(HALT, 0),                     # 16
    ]


def programa(com_io):
    b = LIMITE
    return [
        tipo_i(ADDI, 0, 1, 5),              # 896 r1 = 5
        tipo_i(ADDI, 0, 2, 0),              # 897 r2 = 0
        tipo_i(BEQ, 1, 0, b + 7),           # 898 laco: r1 == 0 -> 903
        tipo_r(ADD, 2, 1, 2),               # 899 r2 += r1
        tipo_i(SUBI, 1, 1, 1),              # 900 r1--
        salto(J, b + 2),                    # 901
        tipo_i(ADDI, 0, 9, 99),             # 902 nunca
        tipo_i(SW, 0, 2, 10),               # 903 RAM[10] = r2
        salto(JAL, b + 13),                 # 904 sub-rotina
        tipo_i(LW, 0, 4, 10),               # 905 r4 = RAM[10]
        so_rs(OUTPUT, 2) if com_io else tipo_i(ADDI, 0, 7, 1),   # 906
        so_rs(HALT, 0),                     # 907
        tipo_i(ADDI, 0, 9, 99),             # 908 nunca
        tipo_i(ADDI, 0, 5, 7),              # 909 sub-rotina: r5 = 7
        so_rs(JR, 31),                      # 910 volta para 905
    ]


for nome, quantum, com_io in (("q0", 0, True), ("q1", 1, True), ("q3", 3, True), ("q29", 29, True)):
    s = so(quantum)
    imagem = s + [0] * (LIMITE - len(s)) + programa(com_io)
    saida = Path(__file__).with_name(f"preempcao_{nome}.bin")
    saida.write_text("".join(f"{w:032b}\n" for w in imagem), encoding="ascii", newline="\n")
    print(f"{saida}: quantum {quantum}, {'com' if com_io else 'sem'} OUTPUT no programa")
