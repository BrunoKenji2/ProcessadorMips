// Banco de 64 registradores de 32 bits, 3 leituras assincronas, escrita em negedge.
//
// HI/LO foram REMOVIDOS. Antes `regs[62]` e `regs[63]` eram LO e HI, escritos
// pelo caminho de 64 bits de MULT/DIV -- que nunca chegou a existir: a ULA fixa
// `sign_hilo` em 0 e os trechos de 64 bits estao comentados (ULA.v:33-37,45-48).
// Eram, na pratica, dois registradores inutilizaveis e uma armadilha: qualquer
// tentativa futura de ligar o caminho de 64 bits destruiria o que estivesse neles.
// Com a remocao, os 64 registradores sao todos iguais e todos utilizaveis.
//
// Consequencias em outros arquivos:
//   - MFHI (001001) e MFLO (001010) continuam sendo decodificados por Controle.v,
//     mas agora leem 32'b0. O compilador nunca os emitiu; ficam livres para
//     reaproveitamento (ver CLAUDE.md).
//   - As entradas G e H do MUX8 em CPU.v:82 ficaram livres (amarradas a 32'b0).
module Registradores (endereco_leitura1, endereco_leitura2, endereco_escrita, clock, writeRegs, dados_escrita_32, leituraRS, leituraRT, leituraRD);
input [5:0] endereco_leitura1;
input [5:0] endereco_leitura2;
input [5:0] endereco_escrita; //enderecos de leitura e escrita
input clock, writeRegs; //sinais de escrita e clock
input [31:0] dados_escrita_32; //valor que sera escrito na memoria
output [31:0] leituraRS; //saida que fornece o valor armazenado
output [31:0] leituraRD; //saida que fornece o valor armazenado
output [31:0] leituraRT; //saida que fornece o valor armazenado

reg[31:0] regs [63:0]; // declaracao da memoria em si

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

endmodule