// HD: memoria so de leitura com os programas que o SO copia para a memoria
// de instrucoes. O conteudo vem de "hd.txt", gerado por gera_hd.py -- uma
// palavra de 32 bits por linha, em binario (mesmo formato do test.txt).
//
// Layout (ver gera_hd.py e PLANO-SO.md): slots fixos de 128 palavras, o
// tamanho da area de usuario. 2048 palavras = 16 slots.
//   [k*128]                T = tamanho do programa k, em instrucoes (0 = vazio)
//   [k*128+1..k*128+T]     as instrucoes
//
// Leitura registrada na POSEDGE: o endereco sai da instrucao corrente (que o
// registrador de instrucao carregou na negedge anterior), o dado fica pronto na
// posedge e o banco de registradores faz o writeback na negedge seguinte --
// o mesmo instante em que o SW escreve na RAM. Endereco registrado tambem e o
// que o Quartus precisa para inferir M9K em vez de 32k bits de LUT.

module HD
#(parameter DATA_WIDTH=32, parameter ADDR_WIDTH=11, parameter ARQUIVO="hd.txt")
(
	input [(ADDR_WIDTH-1):0] addr,
	input clk,
	output reg [(DATA_WIDTH-1):0] q
);

	// [0:N-1], e nao [N-1:0] como na ROM: com o indice crescente o $readmemb
	// carrega a primeira linha no endereco 0 em qualquer simulador (ver
	// CLAUDE.md, armadilha 5).
	reg [DATA_WIDTH-1:0] hd[0:2**ADDR_WIDTH-1];

	initial
	begin
		$readmemb(ARQUIVO, hd);
	end

	always @ (posedge clk)
	begin
		q <= hd[addr];
	end

endmodule
