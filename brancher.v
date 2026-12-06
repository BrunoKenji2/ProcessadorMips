module brancher
#(parameter LARGURA = 10)   // largura do PC (CPU.v, PC_BITS)
(
    input [LARGURA-1:0] in,
    input jump,
    input branch,
	 input out1ULA,
    input clk,
    output reg [LARGURA-1:0] address
    );

always @ (*)
begin
   if(jump)
		address = in;
	else if (branch && out1ULA)
		address = in;
	else
		address = {LARGURA{1'b0}};
end

endmodule
