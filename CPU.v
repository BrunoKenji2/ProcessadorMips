// LIMITE_USUARIO: primeiro endereco da area de usuario da IRAM (PLANO-SO.md,
// item 4). 0 = nao existe area de usuario, que e o processador de antes do SO.
// Com o SO: 896 -- o SO em [0..895] e UM programa por vez em [896..1023].
module CPU #(parameter LIMITE_USUARIO = 896) (
    input clock,
    input reset,
	input button,
    input [16:0] switches,
    output [6:0] display1,
    output [6:0] display2,
    output [6:0] display3,
    output [6:0] display4,
    output [6:0] display5,
    output [6:0] display6,
    output [6:0] display7,
	output [31:0] instruction, rsval, rdval, rtval, disp,
	output [7:0] addrrom, addrpc,
	output teste,
    output [5:0] writeAddr,
    output [31:0] ramIn,
    output [31:0] ramOut,
	 output [31:0] ZERO
    );

// Largura do PC e do endereco da IRAM: 1024 palavras (IRAM de 10 bits).
localparam PC_BITS = 10;

wire [3:0] controleULA;
wire [31:0] rs;
wire [31:0] rt;
wire [31:0] rd;
wire [31:0] out32ULA;
wire out1ULA;
wire [31:0] instrucao;
wire [31:0] regvalue32;
wire [31:0] in2ula;
// `readregs` continua sendo acionado pelo Controle mas nao e lido por ninguem.
wire writeregs;
wire [5:0] addr_read_ram;
wire [5:0] addr_write_ram;
wire [31:0] data_write_ram;
wire [31:0] outram;
wire [PC_BITS-1:0] addr_read_rom;
wire controleJump;
wire [PC_BITS-1:0] pc_addr;
wire controleBranch;
wire controleImediato;
wire controleJumpReg;
wire [2:0] controleRegWrite;
wire controleMemWrite;
wire outuse;
wire [1:0] extent;
wire [PC_BITS-1:0] JumpAddress;
wire OutputReset;
wire outoutput;
wire halt;
wire inputuse;
wire readregs;
wire outreg;
wire [31:0] data_display;
wire clk;
wire [5:0] write_addr; // Endereco de escrita do registrador destino
wire [1:0] rTD; // Seleciona o endereco de escrita do registrador destino
wire [PC_BITS-1:0] JalAddress;
wire [31:0] imm32;
DivFreq DivFreq_inst(clock, clk);

brancher #(PC_BITS) brancher_inst(JumpAddress, controleJump, controleBranch, out1ULA, clk, pc_addr);

MUX2 mux_jump_reg(instrucao[PC_BITS-1:0], rs[PC_BITS-1:0], controleJumpReg, JumpAddress);

wire volta_so; // HALT de programa: o PC salta para o $ra do SO (rs, lido do regs[63])
ProgramCounter #(PC_BITS) pc_inst(clk, reset, inputuse, halt, button, controleJump, controleBranch, out1ULA, pc_addr, volta_so, rs[PC_BITS-1:0], JalAddress, addr_read_rom);

// LHD le o HD e SWI escreve na IRAM, os dois no endereco rs+imm da ULA, como LW/SW
// (PLANO-SO.md, item 7). O dado do SWI e o rt, como o do SW na RAM de dados.
wire iram_we = (instrucao[31:26] == 6'b001010); // SWI: decodificado aqui para nao mudar as portas do Controle
wire [31:0] hd_q;
HD hd_inst(out32ULA[10:0], clk, hd_q);          // le na posedge; o dado vai para a entrada G do MUX8

IRAM #(.ADDR_WIDTH(PC_BITS)) iram_inst(addr_read_rom, out32ULA[PC_BITS-1:0], rt, iram_we, clk, instrucao);

Controle controle_inst(instrucao[31:26], controleULA, controleImediato, writeregs, readregs, controleRegWrite, controleMemWrite, controleJump, controleBranch, controleJumpReg, outuse, extent, OutputReset, inputuse, outreg, rTD, halt);

//add 32 para usar os 32 regs de cima para o SO
// O modo e o da instrucao: gravado na negedge junto com o fetch (a IRAM le
// mem[pc] na mesma borda), e nao recalculado quando o pc avanca. Assim o JAL
// do executar() grava o $ra no banco do SO (PLANO-SO.md, item 4b).
reg modo_so = (LIMITE_USUARIO != 0);   // o processador liga no SO, em pc=0
always @(negedge clk)
	modo_so <= (addr_read_rom < LIMITE_USUARIO);

// Instrucao de programa (so existe com area de usuario)
wire modo_usuario = (LIMITE_USUARIO != 0) && !modo_so;

// HALT de programa: le o $ra do SO (63) pela porta do rs, para o ProgramCounter
//
// O bit 5 do numero do registrador escolhe o banco, so no SO: 0..31 sao os
// registradores do SO (regs[32..63]) e 32..63 os do programa (regs[0..31]) --
// e assim que salvaContexto/restauraContexto alcancam o banco do programa com
// SW/LW comuns. No programa o bit 5 e ignorado: ele nunca alcanca o SO.
assign volta_so = modo_usuario;
wire [5:0] ende_leitura1 = (volta_so && halt) ? 6'd63 : {modo_so & ~instrucao[25], instrucao[24:20]};
wire [5:0] ende_leitura2 = {modo_so & ~instrucao[19], instrucao[18:14]};
wire [5:0] ende_escrita  = {modo_so & ~write_addr[5], write_addr[4:0]};   // depois do MUX: cobre o $ra (31) do JAL

Registradores registradores_inst(ende_leitura1, ende_leitura2, ende_escrita, clk, writeregs, regvalue32, rs, rt, rd);

MUX mux_reg_write_addr(instrucao[19:14], instrucao[13:8], 6'b011111, 6'b0, rTD, write_addr);

MUX8 mux_reg(out32ULA, outram, switches, instrucao[13:0], rs, JalAddress, hd_q, 32'b0, controleRegWrite, regvalue32);

ExtensorBit14 extensor_inst(instrucao[13:0], imm32);

MUX mux_imm(rt, imm32, 32'b0, 32'b0, controleImediato, in2ula);

ULA ULA_inst(controleULA, rs, in2ula, 32'b0, out32ULA, out1ULA);

MUX2 mux_ram_reg(outram, rs, outreg, data_display);

// RAM seccionada (PLANO-SO.md, item 9): secoes de 128, o SO na 0 e o programa
// na `secao` -- 64 de dados e, acima, o contexto. O endereco do programa e
// cortado em 6 bits ANTES de receber a secao, entao ele nunca sai dos proprios
// 64 (um 70 vira 6). O SO ve o endereco fisico. Sem area de usuario, o corte
// em 6 bits de sempre.
//
// SECAO rs (100111): o SO escolhe a secao do programa (definirSecao). Liga em
// 1, a secao de antes do registrador. Ignorada fora do SO.
wire secao_we = (instrucao[31:26] == 6'b100111) && modo_so;
reg [3:0] secao = 4'd1;
always @(posedge clk)
	if (secao_we) secao <= rs[3:0];

wire [10:0] ende_ram = modo_usuario             ? {secao, 1'b0, out32ULA[5:0]} :
                       (LIMITE_USUARIO != 0)    ? out32ULA[10:0] :
                                                  {5'd0, out32ULA[5:0]};

RAMDualPortDualClock ram_inst(rt, ende_ram, ende_ram, controleMemWrite, clk, outram);

OutputMod output_inst(data_display, instrucao[25:20], OutputReset, clk, outuse, outoutput, display1, display2, display3, display4, display5, display6, display7);

assign instruction = instrucao;
assign rsval = rs;
assign rdval = regvalue32;
assign rtval = rt;
assign disp = data_display;
assign addrrom = addr_read_rom[7:0];   // LEDs: so os 8 bits baixos do PC (pinagem de 8)
assign addrpc = JalAddress[7:0];
assign teste = controleJump;
assign writeAddr = ende_escrita;   // o registrador fisico, ja com o bit do banco
assign ramIn = rt;
assign ramOut = outram;
assign ZERO = 32'b0;

endmodule