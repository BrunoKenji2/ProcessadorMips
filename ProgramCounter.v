module ProgramCounter
#(parameter LARGURA = 10)   // largura do PC (CPU.v, PC_BITS): IRAM de 2**LARGURA palavras
(
  input clk,
  input reset,
  input enable,
  input halt,
  input button,
  input jump,
  input branch,
  input out1ULA,
  input [LARGURA-1:0] addr,
  input volta_so,              // instrucao corrente e de programa (modo usuario): o HALT volta ao SO
  input [LARGURA-1:0] ra_so,   // o $ra do SO (regs[63]), gravado pelo executar()
  output reg [LARGURA-1:0] JalAddress,
  output reg [LARGURA-1:0] pc
);
  integer PrimeiroClock = 1;

  // Instrucao de I/O (INPUT/OUTPUT, `enable`) so avanca no APERTO do KEY0, nao
  // enquanto ele esta apertado: com o clock rapido um aperto dura milhares de
  // ciclos e liberaria todos os I/O seguintes de uma vez. KEY0 e ativo-baixo
  // (1 = solto) e ja tem debounce na placa; `botao_sinc` sincroniza o botao
  // com o clk antes de compara-lo, e `botao_ant` e o valor do ciclo anterior.
  reg botao_sinc = 1'b1;
  reg botao_ant  = 1'b1;
  wire aperto = botao_ant && !botao_sinc;   // solto antes, apertado agora: 1 ciclo por aperto

  always @(posedge clk)
  begin
    botao_sinc <= button;
    botao_ant  <= botao_sinc;

    if (PrimeiroClock == 1)
    begin
      pc <= 0;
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
      // Em modo usuario o HALT devolve o controle ao SO: salta para o $ra do
      // SO, logo depois do executar() (PLANO-SO.md, item 4b). O HALT do proprio
      // SO continua segurando o PC: e o fim de tudo.
      pc <= volta_so ? ra_so : pc;
    end
    else if (reset)
      pc <= 0;
    else if (jump)
    begin
      JalAddress <= pc + 1;
      pc <= addr;
    end
	  else if (branch && out1ULA)
		  pc <= addr;
    else if ((!enable) || aperto)
      pc <= pc + 1;
  end
endmodule