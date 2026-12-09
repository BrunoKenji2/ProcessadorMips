// Banco de 64 registradores de 32 bits, 3 leituras assincronas, escrita em negedge.
//
// HI/LO foram REMOVIDOS. Antes `regs[62]` e `regs[63]` eram LO e HI, escritos
// pelo caminho de 64 bits de MULT/DIV -- que nunca chegou a existir: a ULA fixa
// `sign_hilo` em 0 e os trechos de 64 bits estavam comentados (ja removidos).
// Eram, na pratica, dois registradores inutilizaveis e uma armadilha: qualquer
// tentativa futura de ligar o caminho de 64 bits destruiria o que estivesse neles.
// Com a remocao, os 64 registradores sao todos iguais e todos utilizaveis.
//
// Consequencias em outros arquivos:
//   - Os opcodes de MFHI (001001) e MFLO (001010) ficaram livres e foram
//     reaproveitados pelo LHD e pelo SWI do SO (ver CLAUDE.md, secao 4).
//   - A entrada G do MUX8 do CPU.v recebe a saida do HD (LHD); a H, o EPC ou a
//     CAUSA (MFC0, Marco 3).
//
// leituraRA_SO: o regs[63], o $ra do SO, lido direto (sem endereco). E para onde
// o PC volta no HALT de programa e no timer (PLANO-SO.md, Marco 3): o timer
// interrompe instrucoes que usam a porta do rs, entao a volta nao pode usa-la.
module Registradores (endereco_leitura1, endereco_leitura2, endereco_escrita, clock, writeRegs, dados_escrita_32, leituraRS, leituraRT, leituraRD, leituraRA_SO);
input [5:0] endereco_leitura1;
input [5:0] endereco_leitura2;
input [5:0] endereco_escrita;
input clock, writeRegs;
input [31:0] dados_escrita_32;
output [31:0] leituraRS;
output [31:0] leituraRD;
output [31:0] leituraRT;
output [31:0] leituraRA_SO; //o $ra do SO, regs[63]

reg[31:0] regs [63:0];

always @ (negedge clock)
begin
    if (writeRegs)
    begin
        regs[endereco_escrita] = dados_escrita_32;
    end

end

assign leituraRD = regs[endereco_escrita];
assign leituraRS = regs[endereco_leitura1];
assign leituraRT = regs[endereco_leitura2];
assign leituraRA_SO = regs[63];

endmodule