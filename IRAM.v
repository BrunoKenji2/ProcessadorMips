//1024 palavras sendo [0:895] SO [896:1023] programa -> 128 espaços

module IRAM
#(parameter DATA_WIDTH=32, parameter ADDR_WIDTH=8, parameter ARQUIVO="test.txt")
(
	input [(ADDR_WIDTH-1):0] read_addr,
	input [(ADDR_WIDTH-1):0] write_addr,
	input [(DATA_WIDTH-1):0] data,
	input we, clk,
	output reg [(DATA_WIDTH-1):0] q
);

	// [0:N-1], e nao [N-1:0] como a ROM tinha: com o indice crescente o
	// $readmemb carrega a primeira linha no endereco 0 em qualquer simulador
	// (CLAUDE.md, armadilha 5).
	reg [DATA_WIDTH-1:0] mem[0:2**ADDR_WIDTH-1];

	// Sem zerar o resto: as palavras alem do programa ficam em X na simulacao,
	// e e por isso que o detector legado do tb_cpu.v percebe binario sem HALT.
	initial
	begin
		$readmemb(ARQUIVO, mem);
	end

	always @ (negedge clk)
	begin
		q <= mem[read_addr];
	end

	always @ (posedge clk)
	begin
		if (we)
			mem[write_addr] <= data;
	end

endmodule
