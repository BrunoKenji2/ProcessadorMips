module ProgramCounter
#(parameter LARGURA = 10)   // largura do PC (CPU.v, PC_BITS): IRAM de 2**LARGURA palavras
(
  input clk,
  input reset,
  input eh_io,                 // a instrucao e de I/O: INPUT, OUTPUT (e HALT); o inputuse do Controle
  input halt,
  input button,
  input jump,
  input branch,
  input out1ULA,
  input [LARGURA-1:0] addr,
  input volta_so,              // instrucao corrente e de programa (modo usuario): o HALT volta ao SO
  input [LARGURA-1:0] ra_so,   // o $ra do SO (regs[63]), gravado pelo executar()
  input timer,                 // o quantum do programa acabou neste ciclo (CPU.v)
  output reg [LARGURA-1:0] JalAddress,
  output reg [LARGURA-1:0] pc,
  output reg [LARGURA-1:0] epc = 0,   // onde o programa parou: a proxima instrucao dele
  output reg [1:0] causa = 0,         // por que voltou ao SO: 1 = HALT, 2 = timer
  output esperando_io                 // INPUT/OUTPUT parado esperando o KEY0: nao executa
);
  integer PrimeiroClock = 1;

  // Instrucao de I/O (INPUT/OUTPUT, `eh_io`) so avanca no APERTO do KEY0, nao
  // enquanto ele esta apertado: com o clock rapido um aperto dura milhares de
  // ciclos e liberaria todos os I/O seguintes de uma vez. KEY0 e ativo-baixo
  // (1 = solto) e ja tem debounce na placa; `botao_sinc` sincroniza o botao
  // com o clk antes de compara-lo, e `botao_ant` e o valor do ciclo anterior.
  reg botao_sinc = 1'b1;
  reg botao_ant  = 1'b1;
  wire aperto = botao_ant && !botao_sinc;   // solto antes, apertado agora: 1 ciclo por aperto

  // Instrucao de I/O que neste ciclo NAO executa: o PC fica parado esperando o
  // aperto. O HALT tambem liga `eh_io` no Controle, mas nao espera o botao.
  assign esperando_io = eh_io && !halt && !aperto;

  // O pc seguinte, sem interrupcao: salto, desvio tomado, pc+1, ou o mesmo pc
  // (I/O esperando o botao). No timer ele vai para o EPC e o pc salta para o SO:
  // a instrucao corrente termina normalmente e o programa retoma na seguinte
  // (PLANO-SO.md, Marco 3). O timer nunca dispara numa espera de I/O (Timer.v,
  // !esperando_io): o EPC de um I/O e sempre a instrucao seguinte a ele.
  //
  // Combinacional (always @*): todo ramo atribui `proximo`, entao nao vira latch.
  reg [LARGURA-1:0] proximo;
  always @(*)
  begin
    if (jump)                    // J, JAL, JR, JALR: o alvo do salto
      proximo = addr;
    else if (branch && out1ULA)  // BEQ tomado: o alvo do desvio
      proximo = addr;
    else if (!eh_io || aperto)   // instrucao comum, ou I/O liberado pelo aperto
      proximo = pc + 1;
    else                         // I/O esperando o KEY0: fica no mesmo pc
      proximo = pc;
  end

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
      // SO continua segurando o PC: e o fim de tudo. O HALT ganha do timer.
      if (volta_so)
      begin
        pc <= ra_so;
        causa <= 2'd1;
      end
    end
    else if (reset)
      pc <= 0;
    else
    begin
      if (jump)
        JalAddress <= pc + 1;   // o JAL interrompido pelo timer ainda grava o $ra dele
      if (timer)
      begin
        epc <= proximo;
        causa <= 2'd2;
        pc <= ra_so;
      end
      else
        pc <= proximo;
    end
  end
endmodule