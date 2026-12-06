// Testbench para o ProcessadorMIPS (CPU.v) com Icarus Verilog.
//
// Carrega o programa na IRAM a partir de "test.txt" no diretorio de trabalho
// (parametro ARQUIVO de IRAM.v, que o CPU.v nao muda), roda ate o fim do
// programa e imprime cada OUTPUT executado.
//
// Uso:
//   iverilog -g2005 -o cpu.vvp sim/tb_cpu.v <fontes .v>
//   cd <dir com test.txt> && vvp cpu.vvp +maxciclos=20000 +verbose
//
// Entradas de input(): lidas de "entradas.txt" (um valor hexadecimal por
// linha) no diretorio de trabalho. Cada instrucao INPUT consome o proximo.

`timescale 1ns / 1ps

module tb_cpu;

  // Repassado ao CPU. O run.sh compila com -Ptb_cpu.LIMITE_USUARIO=896 para o
  // modo `so`; com 0 (padrao) o processador e o de antes do SO.
  parameter LIMITE_USUARIO = 0;

  // ---------------------------------------------------------------- estimulo
  reg         clock    = 1'b0;
  reg         reset    = 1'b0;
  reg         button   = 1'b1;   // KEY0 e ativo-baixo: 1 = solto (ver "botao" abaixo)
  reg  [16:0] switches = 17'd0;

  wire [6:0]  display1, display2, display3, display4, display5, display6, display7;
  wire [31:0] instruction, rsval, rdval, rtval, disp;
  wire [7:0]  addrrom, addrpc;
  wire        teste;
  wire [5:0]  writeAddr;
  wire [31:0] ramIn, ramOut, ZERO;

  CPU #(.LIMITE_USUARIO(LIMITE_USUARIO)) dut (
    .clock(clock), .reset(reset), .button(button), .switches(switches),
    .display1(display1), .display2(display2), .display3(display3),
    .display4(display4), .display5(display5), .display6(display6),
    .display7(display7),
    .instruction(instruction), .rsval(rsval), .rdval(rdval), .rtval(rtval),
    .disp(disp), .addrrom(addrrom), .addrpc(addrpc), .teste(teste),
    .writeAddr(writeAddr), .ramIn(ramIn), .ramOut(ramOut), .ZERO(ZERO)
  );

  // DivFreq divide por 10.001 para dar ~5 kHz na placa. Em simulacao isso
  // seria lento a toa: com FREQ=1 o clock_div vira um pulso a cada 2 ciclos.
  defparam dut.DivFreq_inst.FREQ = 1;

  always #5 clock = ~clock;

  // ------------------------------------------------------------------ estado
  integer ciclos     = 0;
  integer n_outputs  = 0;
  integer n_inputs   = 0;
  integer maxciclos  = 20000;
  integer verbose    = 0;
  integer nunca_aperta = 0;
  integer fim_entradas = 0;
  integer i;

  reg [31:0] entradas [0:63];   // valores para input(), em hexadecimal

  // ------------------------------------------------------- inicializacao
  // A FPGA zera esses registradores no power-on; a simulacao os deixa em X.
  // Sem isto o design nao sai do lugar (ver BUGS.md: H-01 e H-02).
  initial begin
    // +fim_entradas: o SO do menu nunca para, entao a simulacao termina no
    // primeiro input() sem valor na lista -- as posicoes nao lidas ficam em X.
    // Sem ele, input() alem da lista le 0, como sempre.
    if ($test$plusargs("fim_entradas")) fim_entradas = 1;
    for (i = 0; i < 64; i = i + 1) entradas[i] = fim_entradas ? 32'bx : 32'd0;
    $readmemh("entradas.txt", entradas);

    // DivFreq.v:8 - counter nunca e resetado; em X o comparador nunca casa
    // e clock_div fica preso, ou seja, a CPU nunca recebe clock.
    dut.DivFreq_inst.counter    = 27'd0;
    dut.DivFreq_inst.clock_div  = 1'b0;

    // Registradores.v:15 - banco sem reset. regs[0] e o $zero, que o
    // compilador usa o tempo todo, mas nao e hardwired em hardware.
    for (i = 0; i < 64; i = i + 1) dut.registradores_inst.regs[i] = 32'd0;

    if ($value$plusargs("maxciclos=%d", maxciclos)) ;
    if ($test$plusargs("verbose")) verbose = 1;
    // KEY0 nunca apertado: as instrucoes de I/O travam o PC esperando o botao
    // -- que e o comportamento real da placa. Serve para observar a semantica
    // de HALT; com I/O o programa nao avanca.
    if ($test$plusargs("button_solto")) nunca_aperta = 1;
    if ($test$plusargs("vcd")) begin
      $dumpfile("cpu.vcd");
      $dumpvars(0, tb_cpu);
    end

    switches = entradas[0][16:0];

    // Pulso de reset curto, retirado antes da primeira borda de clk da CPU.
    // Nao alongue: `reset` so forca o PC a zero, nao inibe o datapath, entao
    // enquanto estiver ativo a instrucao 0 e re-executada a cada ciclo
    // (inofensivo so porque o preambulo do compilador e `ADDI $sp,$sp,0`).
    // O ProgramCounter ja zera o PC sozinho na primeira borda (PrimeiroClock).
    reset = 1'b1;
    #4;
    reset = 1'b0;
  end

  // ------------------------------------------------- alimentacao do input()
  // Cada instrucao INPUT (opcode 100010) amostra `switches` no ciclo em que
  // esta em `instrucao`. Trocamos o valor assim que a instrucao aparece.
  always @(dut.instrucao) begin
    if (dut.instrucao[31:26] === 6'b100010) begin
      if (fim_entradas && $isunknown(entradas[n_inputs])) begin
        $display("FIM: input() sem valor na lista em pc=%0d (ciclo %0d) -- entradas esgotadas",
                 dut.addr_read_rom, ciclos);
        resumo;
        $finish;
      end
      switches = entradas[n_inputs][16:0];
      if (verbose)
        $display("  [input] switches <= %0d", entradas[n_inputs]);
      n_inputs = n_inputs + 1;
      if (n_inputs > 63) n_inputs = 63;
    end
  end

  // ------------------------------------------------------------------ botao
  // O ProgramCounter so libera uma instrucao de I/O no aperto (solto ->
  // apertado). Enquanto uma espera, o botao alterna a cada ciclo: aperta,
  // solta, aperta... e o PC avanca no primeiro aperto que o sincronizador
  // entrega -- 2 ciclos por I/O. Fora de I/O o botao fica solto. O #1 espera
  // a instrucao nova (carregada nesta negedge) chegar ao `inputuse`.
  always @(negedge dut.clk) #1 begin
    if (nunca_aperta || dut.inputuse !== 1'b1) button = 1'b1;
    else                                         button = ~button;
  end

  // ---------------------------------------------------------- laco principal
  always @(posedge dut.clk) begin
    ciclos = ciclos + 1;

    if (verbose)
      $display("[%4d] pc=%3d %s instr=%b op=%b",
               ciclos, dut.addr_read_rom, dut.modo_so ? "S" : "U",
               dut.instrucao, dut.instrucao[31:26]);

    // OUTPUT em execucao: `outuse` vem do Controle, `data_display` e o valor.
    // A instrucao se repete enquanto espera o botao; conta so no ciclo em que
    // o aperto a libera.
    if (dut.outuse === 1'b1 && dut.pc_inst.aperto === 1'b1) begin
      // `valor` e o dado real no barramento; `display` e o que os 4 digitos
      // HEX0-3 mostrariam na placa. Divergem acima de 9999 (ver BUGS.md H-14).
      $display("OUTPUT[%0d] = %0d   (pc=%0d, ciclo %0d)   display=%0d%0d%0d%0d",
               n_outputs, $signed(dut.data_display), dut.addr_read_rom, ciclos,
               dut.output_inst.bcd_reg[15:12], dut.output_inst.bcd_reg[11:8],
               dut.output_inst.bcd_reg[7:4],   dut.output_inst.bcd_reg[3:0]);
      n_outputs = n_outputs + 1;
    end

    // Fim de programa, caminho explicito: o compilador emite HALT no fim do
    // main. O HALT segura o PC para sempre (H-04), entao sem este detector a
    // simulacao so terminaria no teto de ciclos.
    // HALT de programa com area de usuario: nao e o fim, o PC volta ao SO
    // (PLANO-SO.md, item 4b). So o HALT do proprio SO encerra.
    if (dut.halt === 1'b1 && dut.volta_so === 1'b1)
      $display("VOLTA: HALT do programa em pc=%0d (ciclo %0d) -> SO em pc=%0d",
               dut.addr_read_rom, ciclos, dut.rs[9:0]);
    else if (dut.halt === 1'b1) begin
      $display("FIM: HALT em pc=%0d (ciclo %0d) -- fim do programa",
               dut.addr_read_rom, ciclos);
      resumo;
      $finish;
    end

    // Fim de programa, caminho legado: binarios gerados antes do HALT nao tem
    // instrucao de parada, entao o PC passa da ultima instrucao e busca uma
    // palavra nao inicializada da ROM (X).
    if (ciclos > 4 && $isunknown(dut.instrucao)) begin
      $display("FIM: instrucao nao inicializada em pc=%0d (ciclo %0d) -- fim do programa",
               dut.addr_read_rom, ciclos);
      resumo;
      $finish;
    end

    if (ciclos >= maxciclos) begin
      $display("FIM: teto de %0d ciclos atingido em pc=%0d -- possivel laco infinito",
               maxciclos, dut.addr_read_rom);
      resumo;
      $finish;
    end
  end

  task resumo;
    begin
      $display("----");
      $display("ciclos=%0d outputs=%0d inputs_consumidos=%0d", ciclos, n_outputs, n_inputs);

      // Mapa de memoria: o compilador poe as globais descendo de 63 e a pilha
      // subindo de 0, numa RAM de 64 palavras. Sem verificacao de colisao.
      // Com area de usuario, mostra os dois bancos: regs[32..63] e do SO,
      // regs[0..31] do programa (CPU.v, banco por modo).
      if (LIMITE_USUARIO != 0) begin
        banco("SO:      ", 32);
        banco("usuario: ", 0);
      end else
        banco("", 0);

      // Com area de usuario a RAM e seccionada (PLANO-SO.md, item 9): o SO
      // usa [0..63] e o programa, em modo usuario, a secao do registrador
      // `secao` (1 ate o SO escolher outra). RAM[0..6] sao as variaveis do
      // so.txt (k, base, tam, i, w, op, sempre).
      if (LIMITE_USUARIO != 0) begin
        regiao("RAM SO:      ", 0);
        $write("secao %0d -> ", dut.secao);
        regiao("RAM secao:   ", dut.secao * 128);
        $display("RAM[0..6] (variaveis do SO: k base tam i w op sempre) = %0d %0d %0d %0d %0d %0d %0d",
                 dut.ram_inst.ram[0], dut.ram_inst.ram[1], dut.ram_inst.ram[2], dut.ram_inst.ram[3],
                 dut.ram_inst.ram[4], dut.ram_inst.ram[5], dut.ram_inst.ram[6]);
      end else
        regiao("RAM: ", 0);
    end
  endtask

  // Palavras nao-zero numa janela de 64 da RAM e o maior endereco escrito,
  // relativo ao inicio da janela (o endereco que o programa ve).
  task regiao(input [13*8-1:0] nome, input integer inicio);
    integer w, ocupadas, topo;
    begin
      ocupadas = 0; topo = -1;
      for (w = 0; w < 64; w = w + 1)
        if (dut.ram_inst.ram[inicio + w] !== 32'd0) begin
          ocupadas = ocupadas + 1;
          if (w > topo) topo = w;
        end
      $display("%0s%0d palavras nao-zero, maior endereco escrito = %0d (de 63)",
               nome, ocupadas, topo);
    end
  endtask

  // $sp, $fp, $ra e $rf de um banco: os registradores 30, 29, 31 e 28 + base.
  task banco(input [9*8-1:0] nome, input integer base);
    begin
      $display("%0s$sp=%0d  $fp=%0d  $ra=%0d  $rf=%0d", nome,
               dut.registradores_inst.regs[base+30], dut.registradores_inst.regs[base+29],
               dut.registradores_inst.regs[base+31], dut.registradores_inst.regs[base+28]);
      if (dut.registradores_inst.regs[base+30] >= 64)
        $display("!! %0s$sp=%0d ESTOUROU a RAM de 64 palavras",
                 nome, dut.registradores_inst.regs[base+30]);
    end
  endtask

endmodule
