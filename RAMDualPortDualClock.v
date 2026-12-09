//2048 instruções -> 11 blocos = 1 SO + 10 para programas
//128 espaços para cada -> 64 variaveis 64 contexto

module RAMDualPortDualClock
#(parameter DATA_WIDTH=32, parameter ADDR_WIDTH=11)
(
	input [(DATA_WIDTH-1):0] data,
	input [(ADDR_WIDTH-1):0] read_addr, write_addr,
	input we, clock,
	output reg [(DATA_WIDTH-1):0] q
);

	reg [DATA_WIDTH-1:0] ram[2**ADDR_WIDTH-1:0];

	initial
	begin
		integer i;
		for (i = 0; i < 2**ADDR_WIDTH; i = i + 1)
			ram[i] = 0;
	end
	always @ (posedge clock)
	begin
		if (we)
			ram[write_addr] <= data;
		// Read (dado antigo se ler e escrever o mesmo endereco: nenhuma
		// instrucao faz as duas coisas)
		q <= ram[read_addr];
	end

endmodule
