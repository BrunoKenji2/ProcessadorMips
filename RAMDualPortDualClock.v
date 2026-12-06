// Quartus Prime Verilog Template
// Simple Dual Port RAM with separate read/write addresses and
//
// 2048 palavras (PLANO-SO.md, item 9): secoes de 128, o SO na 0 e o programa
// k na k+1 -- 64 de dados e 64 de contexto cada. O CPU.v monta o endereco.
//
// Leitura SINCRONA na posedge, como o HD.v: o endereco vem da instrucao
// corrente e o dado fica pronto para o writeback da negedge seguinte (LW). Com
// a leitura assincrona de antes, 2048 palavras virariam ~65 mil flip-flops; com
// a sincrona o Quartus usa blocos M9K. Escrita na mesma posedge (SW).

module RAMDualPortDualClock
#(parameter DATA_WIDTH=32, parameter ADDR_WIDTH=11)
(
	input [(DATA_WIDTH-1):0] data,
	input [(ADDR_WIDTH-1):0] read_addr, write_addr,
	input we, clock,
	output reg [(DATA_WIDTH-1):0] q
);

	// Declare the RAM variable
	reg [DATA_WIDTH-1:0] ram[2**ADDR_WIDTH-1:0];

	initial
	begin
		// Initialize RAM with zeros
		integer i;
		for (i = 0; i < 2**ADDR_WIDTH; i = i + 1)
			ram[i] = 0;
	end
	always @ (posedge clock)
	begin
		// Write
		if (we)
			ram[write_addr] <= data;
		// Read (dado antigo se ler e escrever o mesmo endereco: nenhuma
		// instrucao faz as duas coisas)
		q <= ram[read_addr];
	end

endmodule
