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
	 output [31:0] ZERO,
	 output [7:0] lcd_data,   // LCD 16x2 (LCD.v)
	 output lcd_rs, lcd_en, lcd_rw, lcd_on, lcd_blon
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
wire [5:0] write_addr;
wire [1:0] rTD; // Seleciona o endereco de escrita do registrador destino
wire [PC_BITS-1:0] JalAddress;
wire [31:0] imm32;
DivFreq DivFreq_inst(clock, clk);

brancher #(PC_BITS) brancher_inst(JumpAddress, controleJump, controleBranch, out1ULA, clk, pc_addr);

MUX2 mux_jump_reg(instrucao[PC_BITS-1:0], rs[PC_BITS-1:0], controleJumpReg, JumpAddress);

wire volta_so;                 // instrucao de programa: o HALT dela volta ao $ra do SO (o timer ja traz o modo dentro)
wire timer;                    // o quantum do programa acabou neste ciclo (abaixo)
wire [31:0] ra_so_val;         // regs[63], o $ra do SO, lido direto do banco
wire [PC_BITS-1:0] epc;        // onde o programa parou
wire [1:0] causa;              // por que voltou ao SO: 1 = HALT, 2 = timer
wire esperando_io;             // I/O parado esperando o KEY0: a instrucao nao executa neste ciclo
ProgramCounter #(PC_BITS) pc_inst(clk, reset, inputuse, halt, button, controleJump, controleBranch, out1ULA, pc_addr, volta_so, ra_so_val[PC_BITS-1:0], timer, JalAddress, addr_read_rom, epc, causa, esperando_io);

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

// Timer (PLANO-SO.md, Marco 3): conta as instrucoes de programa e sobe `timer`
// quando o quantum acaba (detalhes no Timer.v). QUANTUM rs (101000) define o
// quantum, so no SO; 0 desliga a preempcao. Unica instancia ligada por nome.
wire quantum_we = (instrucao[31:26] == 6'b101000) && modo_so;
Timer timer_inst(
	.clk(clk),
	.modo_usuario(modo_usuario),
	.esperando_io(esperando_io),
	.quantum_we(quantum_we),
	.quantum_novo(rs[15:0]),
	.timer(timer)
);

// MFC0 rt, imm (101001), builtins lerEPC() e lerCausa(): o SO copia o EPC (onde o programa
// parou) ou a CAUSA (1 = HALT, 2 = timer) para um registrador. O imediato escolhe qual dos dois;
// o valor entra no MUX8 (entrada H) e e gravado no rt. Nome do MIPS: "Move From Coprocessor 0".
wire le_causa = instrucao[0];                      // imediato: 0 = EPC, 1 = CAUSA
wire [31:0] ctrl_lido = le_causa ? causa : epc;    // o que for menor que 32 bits completa com zeros

// LCD rs, imm (100110): o SO mostra no LCD a frase imm, com o numero rs
// (mostrarLcd). So no SO; nao espera o KEY0. O LCD roda no clock de 50 MHz
// da placa (`clock`), nao no `clk` da CPU (detalhes no LCD.v).
wire lcd_we = (instrucao[31:26] == 6'b100110) && modo_so;
LCD lcd_inst(
	.clk(clk),
	.clock(clock),
	.we(lcd_we),
	.frase_nova(instrucao[3:0]),
	.num_novo(rs[13:0]),
	.lcd_data(lcd_data),
	.lcd_rs(lcd_rs),
	.lcd_en(lcd_en),
	.lcd_rw(lcd_rw),
	.lcd_on(lcd_on),
	.lcd_blon(lcd_blon)
);

// O bit 5 do numero do registrador escolhe o banco, so no SO: 0..31 sao os
// registradores do SO (regs[32..63]) e 32..63 os do programa (regs[0..31]) --
// e assim que salvaContexto/restauraContexto alcancam o banco do programa com
// SW/LW comuns. No programa o bit 5 e ignorado: ele nunca alcanca o SO.
assign volta_so = modo_usuario;
wire [5:0] ende_leitura1 = {modo_so & ~instrucao[25], instrucao[24:20]};
wire [5:0] ende_leitura2 = {modo_so & ~instrucao[19], instrucao[18:14]};
wire [5:0] ende_escrita  = {modo_so & ~write_addr[5], write_addr[4:0]};   // depois do MUX: cobre o $ra (31) do JAL

Registradores registradores_inst(ende_leitura1, ende_leitura2, ende_escrita, clk, writeregs, regvalue32, rs, rt, rd, ra_so_val);

MUX mux_reg_write_addr(instrucao[19:14], instrucao[13:8], 6'b011111, 6'b0, rTD, write_addr);

MUX8 mux_reg(out32ULA, outram, switches, instrucao[13:0], rs, JalAddress, hd_q, ctrl_lido, controleRegWrite, regvalue32);

ExtensorBit14 extensor_inst(instrucao[13:0], imm32);

MUX mux_imm(rt, imm32, 32'b0, 32'b0, controleImediato, in2ula);

ULA ULA_inst(controleULA, rs, in2ula, 32'b0, out32ULA, out1ULA);

MUX2 mux_ram_reg(outram, rs, outreg, data_display);





//SECCAO
wire secao_we = (instrucao[31:26] == 6'b100111) && modo_so;
reg [3:0] secao = 4'd1;
always @(posedge clk)
	if (secao_we) secao <= rs[3:0];


//DESLOC END DADOS
wire [5:0] end_programa = out32ULA[5:0];   // o programa so enxerga 0..63

reg [10:0] ende_ram;
always @(*) begin
	if (modo_usuario)
		ende_ram = secao * 128 + end_programa;    // programa: inicio da secao dele + endereco (0..63)
	else if (LIMITE_USUARIO != 0)
		ende_ram = out32ULA[10:0];                // SO: endereco fisico, ve a RAM toda
	else
		ende_ram = end_programa;                  // sem SO: o programa sozinho, 0..63
end

RAMDualPortDualClock ram_inst(rt, ende_ram, ende_ram, controleMemWrite, clk, outram);






OutputMod output_inst(data_display, instrucao[25:20], OutputReset, clk, outuse, outoutput, display1, display2, display3, display4, display5, display6, display7);

assign instruction = instrucao;
assign rsval = rs;
assign rdval = regvalue32;
assign rtval = rt;
assign disp = data_display;
assign addrrom = addr_read_rom[7:0];   // LEDs: so os 8 bits baixos do PC (pinagem de 8)
assign addrpc = JalAddress[7:0];
assign teste = esperando_io;   // LEDR17 (PIN_H15): aceso = INPUT/OUTPUT esperando o KEY0 (era o controleJump)
assign writeAddr = ende_escrita;   // o registrador fisico, ja com o bit do banco
assign ramIn = rt;
assign ramOut = outram;
assign ZERO = 32'b0;

endmodule