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
  wire [7:0]  lcd_data;
  wire        lcd_rs, lcd_en, lcd_rw, lcd_on, lcd_blon;

  CPU #(.LIMITE_USUARIO(LIMITE_USUARIO)) dut (
    .clock(clock), .reset(reset), .button(button), .switches(switches),
    .display1(display1), .display2(display2), .display3(display3),
    .display4(display4), .display5(display5), .display6(display6),
    .display7(display7),
    .instruction(instruction), .rsval(rsval), .rdval(rdval), .rtval(rtval),
    .disp(disp), .addrrom(addrrom), .addrpc(addrpc), .teste(teste),
    .writeAddr(writeAddr), .ramIn(ramIn), .ramOut(ramOut), .ZERO(ZERO),
    .lcd_data(lcd_data), .lcd_rs(lcd_rs), .lcd_en(lcd_en), .lcd_rw(lcd_rw),
    .lcd_on(lcd_on), .lcd_blon(lcd_blon)
  );

  // DivFreq divide por 1.000.000 para dar 50 Hz na placa. Em simulacao isso
  // seria lento a toa: com FREQ=1 o clock_div vira um pulso a cada 2 ciclos.
  defparam dut.DivFreq_inst.FREQ = 1;
  // O LCD conta microssegundos em ciclos de 50 MHz; aqui 1 ciclo = 1 "us", para
  // as esperas do HD44780 (ate 20 ms) nao custarem milhoes de ciclos.
  defparam dut.lcd_inst.CLKS_POR_US = 1;

  // ------------------------------------------------------------------- LCD
  // Duas linhas por mensagem: "LCD pedido" quando o SO executa a instrucao, e
  // "LCD tela" quando os 32 caracteres chegam ao LCD, remontados dos pinos (o
  // LCD le na descida do E). Entre um e outro a CPU segue; se dois pedidos
  // chegam durante uma escrita, so o ultimo vira tela.
  reg [7:0] tela [0:31];
  integer   cursor = 0;
  integer   c;

  always @(posedge dut.clk)
    if (dut.lcd_we === 1'b1)
      $display("LCD pedido: frase %0d, numero %0d   (pc=%0d, ciclo %0d)",
               dut.instrucao[3:0], dut.rs[13:0], dut.addr_read_rom, ciclos);

  always @(negedge lcd_en) begin
    if (lcd_rs === 1'b0 && lcd_data === 8'h80) cursor = 0;
    else if (lcd_rs === 1'b0 && lcd_data === 8'hC0) cursor = 16;
    else if (lcd_rs === 1'b1 && cursor < 32) begin
      tela[cursor] = lcd_data;
      cursor = cursor + 1;
      if (cursor == 32) begin
        $write("LCD tela: [");
        for (c = 0; c < 16; c = c + 1) $write("%c", tela[c]);
        $write("|");
        for (c = 16; c < 32; c = c + 1) $write("%c", tela[c]);
        $display("]   (ciclo %0d)", ciclos);
      end
    end
  end

  always #5 clock = ~clock;

  integer ciclos     = 0;
  integer n_outputs  = 0;
  integer n_inputs   = 0;
  integer maxciclos  = 20000;
  integer verbose    = 0;
  integer nunca_aperta = 0;
  integer fim_entradas = 0;
  integer i;

  reg [31:0] entradas [0:63];   // valores para input(), em hexadecimal

  // ------------------------------------------------ verificador de trocas
  // +trocas (o run.sh liga nos modos so, menu e trocas). Confere, com o SO de
  // verdade, o que a preempcao promete:
  //  1. o timer so dispara em instrucao de programa, na que completa o quantum
  //     (contando so as que executam: a espera do KEY0 nao conta);
  //  2. na interrupcao, fotografa o programa: os 32 registradores do banco
  //     dele, os 64 dados da secao dele e o EPC;
  //  3. quando o SO o retoma, o pc e o EPC da foto, e registradores e dados
  //     sao identicos a ela (nem o SO nem os outros programas estragaram nada);
  //  4. um programa que comeca entra no 896 com os 32 registradores em 0.
  // As saidas de cada programa sao guardadas por slot ("SAIDAS programa k").
  // +quantum=N troca o quantum que o SO escreveu por N (o so.c usa 32): com
  // N = 1, toda instrucao de programa e interrompida.
  integer    verifica_trocas = 0;
  integer    q_forcado = 0;
  reg [31:0] snap_regs [0:319];   // slot*32 + registrador
  reg [31:0] snap_ram  [0:639];   // slot*64 + endereco do programa
  reg [9:0]  snap_epc  [0:9];
  reg        tem_snap  [0:9];     // 1 = o programa foi interrompido e espera a volta
  reg [31:0] saidas    [0:319];   // OUTPUT de cada programa, por slot
  integer    n_saidas  [0:9];
  integer    n_comecos = 0, n_retomadas = 0, n_timers = 0, n_erros_troca = 0;
  integer    n_timer_halt = 0;    // quantum acabou no HALT: o HALT ganhou
  reg        halt_pendente = 0;
  integer    n_instr_prog = 0;
  integer    slot_foto = -1, slot_atual, r, base_ram, difs;
  reg        modo_so_ant = 1'b1;

  // O quantum forcado entra depois que o SO escreve o dele (antes do programa)
  always @(negedge dut.clk)
    if (q_forcado != 0 && dut.timer_inst.quantum != 16'd0 && dut.timer_inst.quantum != q_forcado)
      dut.timer_inst.quantum = q_forcado;

  // Na subida: a instrucao que executa agora (valores de antes da borda)
  always @(posedge dut.clk) if (verifica_trocas) begin
    if (dut.modo_usuario === 1'b1 && dut.esperando_io !== 1'b1)
      n_instr_prog = n_instr_prog + 1;
    // quantum acabando no HALT: o HALT ganha (CAUSA 1), o programa termina
    if (dut.timer === 1'b1 && dut.halt === 1'b1)
      n_timer_halt = n_timer_halt + 1;
    else if (dut.timer === 1'b1) begin
      n_timers = n_timers + 1;
      if (dut.modo_so !== 1'b0) begin
        $display("ERRO TROCA: timer numa instrucao do SO, pc=%0d (ciclo %0d)", dut.addr_read_rom, ciclos);
        n_erros_troca = n_erros_troca + 1;
      end
      if (n_instr_prog != dut.timer_inst.quantum) begin
        $display("ERRO TROCA: timer depois de %0d instrucoes com quantum %0d (ciclo %0d)",
                 n_instr_prog, dut.timer_inst.quantum, ciclos);
        n_erros_troca = n_erros_troca + 1;
      end
      slot_foto = dut.secao - 1;                    // a foto sai na descida (bloco abaixo)
      snap_epc[slot_foto] = dut.pc_inst.proximo;
    end
    if (dut.halt === 1'b1 && dut.volta_so === 1'b1) begin
      tem_snap[dut.secao - 1] = 0;                  // terminou: nao ha volta a conferir
      halt_pendente = 1;                            // a CAUSA tem de virar 1 (conferida na descida)
    end
    if (dut.outuse === 1'b1 && dut.pc_inst.aperto === 1'b1 && dut.modo_usuario === 1'b1
        && n_saidas[dut.secao - 1] < 32) begin
      saidas[(dut.secao - 1) * 32 + n_saidas[dut.secao - 1]] = dut.data_display;
      n_saidas[dut.secao - 1] = n_saidas[dut.secao - 1] + 1;
    end
  end

  // Na descida (+2, depois do writeback e da busca da proxima instrucao)
  always @(negedge dut.clk) if (verifica_trocas) #2 begin
    // CAUSA depois da volta: 1 no HALT (mesmo com o quantum acabando nele), 2 no timer
    if (halt_pendente) begin
      if (dut.causa !== 2'd1) begin
        $display("ERRO TROCA: HALT com CAUSA = %0d (ciclo %0d)", dut.causa, ciclos);
        n_erros_troca = n_erros_troca + 1;
      end
      halt_pendente = 0;
    end
    if (slot_foto >= 0 && dut.causa !== 2'd2) begin
      $display("ERRO TROCA: timer com CAUSA = %0d (ciclo %0d)", dut.causa, ciclos);
      n_erros_troca = n_erros_troca + 1;
    end
    // a foto: a instrucao interrompida ja escreveu o registrador dela
    if (slot_foto >= 0) begin
      for (r = 0; r < 32; r = r + 1)
        snap_regs[slot_foto * 32 + r] = dut.registradores_inst.regs[r];
      base_ram = (slot_foto + 1) * 128;
      for (r = 0; r < 64; r = r + 1)
        snap_ram[slot_foto * 64 + r] = dut.ram_inst.ram[base_ram + r];
      tem_snap[slot_foto] = 1;
      slot_foto = -1;
    end
    // a entrada: a primeira instrucao de programa depois do SO
    if (modo_so_ant === 1'b1 && dut.modo_so === 1'b0) begin
      n_instr_prog = 0;
      slot_atual = dut.secao - 1;
      difs = 0;
      if (tem_snap[slot_atual]) begin               // retomada: tudo igual a foto
        n_retomadas = n_retomadas + 1;
        if (dut.addr_read_rom !== snap_epc[slot_atual]) begin
          $display("ERRO TROCA: programa %0d retomado em pc=%0d, o EPC era %0d (ciclo %0d)",
                   slot_atual, dut.addr_read_rom, snap_epc[slot_atual], ciclos);
          difs = difs + 1;
        end
        for (r = 0; r < 32; r = r + 1)
          if (dut.registradores_inst.regs[r] !== snap_regs[slot_atual * 32 + r]) begin
            $display("ERRO TROCA: programa %0d, registrador %0d = %0d, era %0d (ciclo %0d)",
                     slot_atual, r, dut.registradores_inst.regs[r], snap_regs[slot_atual * 32 + r], ciclos);
            difs = difs + 1;
          end
        base_ram = (slot_atual + 1) * 128;
        for (r = 0; r < 64; r = r + 1)
          if (dut.ram_inst.ram[base_ram + r] !== snap_ram[slot_atual * 64 + r]) begin
            $display("ERRO TROCA: programa %0d, RAM[%0d] = %0d, era %0d (ciclo %0d)",
                     slot_atual, r, dut.ram_inst.ram[base_ram + r], snap_ram[slot_atual * 64 + r], ciclos);
            difs = difs + 1;
          end
        tem_snap[slot_atual] = 0;
      end else begin                                // comeco: no 896, registradores em 0
        n_comecos = n_comecos + 1;
        if (dut.addr_read_rom !== LIMITE_USUARIO) begin
          $display("ERRO TROCA: programa %0d comecou em pc=%0d (ciclo %0d)", slot_atual, dut.addr_read_rom, ciclos);
          difs = difs + 1;
        end
        for (r = 0; r < 32; r = r + 1)
          if (dut.registradores_inst.regs[r] !== 32'd0) begin
            $display("ERRO TROCA: programa %0d comecou com o registrador %0d = %0d (ciclo %0d)",
                     slot_atual, r, dut.registradores_inst.regs[r], ciclos);
            difs = difs + 1;
          end
      end
      if (difs != 0) n_erros_troca = n_erros_troca + 1;
    end
    modo_so_ant = dut.modo_so;
  end

  // Filas de input() por programa (entradas_prog.txt), ate 32 por slot
  integer    prog_entradas = 0;
  reg [31:0] prog_in  [0:319];
  integer    prog_cnt [0:9];
  integer    prog_pos [0:9];
  integer    fd_prog, k_in, v_in, lidos;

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

    for (i = 0; i < 10; i = i + 1) begin prog_cnt[i] = 0; prog_pos[i] = 0; end
    fd_prog = $fopen("entradas_prog.txt", "r");
    if (fd_prog != 0) begin
      prog_entradas = 1;
      while (!$feof(fd_prog)) begin
        lidos = $fscanf(fd_prog, "%d %d\n", k_in, v_in);
        if (lidos == 2 && k_in >= 0 && k_in < 10 && prog_cnt[k_in] < 32) begin
          prog_in[k_in * 32 + prog_cnt[k_in]] = v_in;
          prog_cnt[k_in] = prog_cnt[k_in] + 1;
        end
      end
      $fclose(fd_prog);
    end

    if ($test$plusargs("trocas")) verifica_trocas = 1;
    if ($value$plusargs("quantum=%d", q_forcado)) ;
    for (i = 0; i < 10; i = i + 1) begin tem_snap[i] = 0; n_saidas[i] = 0; end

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
  //
  // Com o arquivo entradas_prog.txt (linhas "slot valor"; o run.sh o escreve a
  // partir de ENTRADAS_PROG), o input() de um PROGRAMA le da fila do slot dele
  // (secao - 1), e o do SO continua lendo o entradas.txt. Assim o resultado nao
  // depende da ordem em que a preempcao intercala os input() dos programas.
  always @(dut.instrucao) begin
    if (dut.instrucao[31:26] === 6'b100010 && prog_entradas &&
        LIMITE_USUARIO != 0 && dut.addr_read_rom >= LIMITE_USUARIO) begin
      k_in = dut.secao - 1;
      if (prog_pos[k_in] >= prog_cnt[k_in]) begin
        $display("FIM: o programa %0d pediu um input() que nao esta na fila dele (ciclo %0d)",
                 k_in, ciclos);
        resumo;
        $finish;
      end
      switches = prog_in[k_in * 32 + prog_pos[k_in]][16:0];
      prog_pos[k_in] = prog_pos[k_in] + 1;
    end
    else if (dut.instrucao[31:26] === 6'b100010) begin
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
               dut.addr_read_rom, ciclos, dut.ra_so_val[9:0]);
    // Timer (Marco 3): a instrucao termina e o programa retoma no EPC.
    else if (dut.timer === 1'b1)
      $display("TIMER: programa em pc=%0d (ciclo %0d), EPC=%0d -> SO em pc=%0d",
               dut.addr_read_rom, ciclos, dut.pc_inst.proximo, dut.ra_so_val[9:0]);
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

      if (verifica_trocas) begin
        $display("TROCAS: %0d timers, %0d comecos e %0d retomadas conferidos, %0d quanta acabando no HALT, %0d erros",
                 n_timers, n_comecos, n_retomadas, n_timer_halt, n_erros_troca);
        for (i = 0; i < 10; i = i + 1)
          if (n_saidas[i] > 0) begin
            $write("SAIDAS programa %0d:", i);
            for (r = 0; r < n_saidas[i]; r = r + 1) $write(" %0d", $signed(saidas[i * 32 + r]));
            $display("");
          end
      end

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
      // `secao` (1 ate o SO escolher outra). RAM[0..9] sao as variaveis do
      // main do so.c, na ordem em que sao declaradas; RAM[53..62] e o pcs[10].
      if (LIMITE_USUARIO != 0) begin
        regiao("RAM SO:      ", 0);
        $write("secao %0d -> ", dut.secao);
        regiao("RAM secao:   ", dut.secao * 128);
        $display("RAM[0..9] (SO: s modo n j k vivos atual base causa q) = %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d",
                 dut.ram_inst.ram[0], dut.ram_inst.ram[1], dut.ram_inst.ram[2], dut.ram_inst.ram[3],
                 dut.ram_inst.ram[4], dut.ram_inst.ram[5], dut.ram_inst.ram[6], dut.ram_inst.ram[7],
                 dut.ram_inst.ram[8], dut.ram_inst.ram[9]);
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
