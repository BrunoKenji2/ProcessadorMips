// 16 slots de 128 palavras -> 2048 palavras

module HD
#(parameter DATA_WIDTH=32, parameter ADDR_WIDTH=11, parameter ARQUIVO="hd.txt")
(
	input [(ADDR_WIDTH-1):0] addr,
	input clk,
	output reg [(DATA_WIDTH-1):0] q
);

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
