// IRAM: memoria de instrucoes com porta de escrita. Substitui o ROMSinglePort.v
// para que o SO possa copiar programas do HD para a area de usuario (PLANO-SO.md,
// item 6). Liga com o conteudo de "test.txt", como a ROM ligava.
//
// Leitura (fetch) na NEGEDGE, como na ROM: o registrador de instrucao carrega a
// proxima instrucao no mesmo instante em que o banco faz o writeback da corrente.
// Escrita na POSEDGE, como o SW na RAM de dados: endereco e dado vem da instrucao
// corrente, estaveis desde a negedge anterior.
//
// Escrever no endereco que esta sendo buscado nao e tratado: o SO roda em
// [0..LIMITE_USUARIO-1] e so escreve acima disso, entao nunca reescreve a si mesmo.
//
// ADDR_WIDTH e parametro: o CPU.v passa o PC_BITS (10, 1024 palavras; PLANO-SO.md,
// item 13). O padrao 8 fica para o sim/tb_iram.v.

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
