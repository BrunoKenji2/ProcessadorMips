module DivFreq
#(parameter FREQ = 999999)   // 50 MHz / (FREQ+1) = 50 Hz: um ciclo a cada 20 ms
(
    input clock,
    output reg clock_div
);

reg [26:0] counter = 27'd0;   // H-01: sem valor inicial nascia X na simulacao

always @(posedge clock) 
begin
    if (counter == FREQ) 
	 begin
        counter <= 27'd0;
        clock_div <= 1'b1;
    end
    else 
	 begin
        counter <= counter + 27'd1;
        clock_div <= 1'b0;
    end
end

endmodule