module ProgramCounter(
  input clk,
  input reset,
  input enable,
  input halt,
  input button,
  input jump,
  input branch,
  input out1ULA,
  input [7:0] addr,
  output reg [7:0] JalAddress,
  output reg [7:0] pc
);
  integer PrimeiroClock = 1;

  always @(posedge clk)
  begin
    if (PrimeiroClock == 1)
    begin
      pc <= 8'b0;
      PrimeiroClock <= 2;
    end
    else if (halt)
    begin
      // HALT segura o PC INCONDICIONALMENTE.
      //
      // Antes havia um `if (!button) pc <= 8'b0;` aqui: com o KEY0 pressionado
      // (button=0, que e o estado "avanca") o HALT ZERAVA o PC e reiniciava o
      // programa em vez de encerra-lo. Era o H-04 do BUGS.md, e virou ativo
      // quando o compilador passou a emitir HALT no fim de todo main.
      //
      // No marco do SO este e o ponto que vira trap: em modo usuario, em vez de
      // segurar, o HALT passa a saltar para o vetor de "programa terminou".
      // Ver PLANO-SO.md.
      pc <= pc;
    end
    else if (reset)
      pc <= 8'b0;
    else if (jump)
    begin
      JalAddress <= pc + 1;
      pc <= addr;
    end
	  else if (branch && out1ULA)
		  pc <= addr;
    else if ((!enable) || (!button))
      pc <= pc + 1;
  end
endmodule