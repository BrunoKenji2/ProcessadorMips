// Testbench do LCD.v sozinho: pede cada frase, com numeros de 1 a 4 digitos, e
// imprime a tela remontada dos pinos (o LCD le o byte na descida do E).
//
//   ./sim/run.sh lcd
//
// No tb_cpu.v a CPU simulada roda ~1 milhao de vezes mais rapido que na placa
// (50 Hz), entao pedidos seguidos se atropelam e so o ultimo vira tela. Aqui
// cada pedido espera a escrita anterior terminar, como na placa, onde uma
// escrita (~2 ms) cabe com folga numa instrucao (20 ms).

`timescale 1ns / 1ps

module tb_lcd;

  reg         clock = 1'b0;   // "50 MHz"
  reg         clk   = 1'b0;   // o da CPU, mais lento
  reg         we    = 1'b0;
  reg  [3:0]  frase = 4'd0;
  reg  [13:0] num   = 14'd0;

  wire [7:0] lcd_data;
  wire       lcd_rs, lcd_en, lcd_rw, lcd_on, lcd_blon;

  LCD #(.CLKS_POR_US(1)) dut (
    .clk(clk), .clock(clock), .we(we), .frase_nova(frase), .num_novo(num),
    .lcd_data(lcd_data), .lcd_rs(lcd_rs), .lcd_en(lcd_en),
    .lcd_rw(lcd_rw), .lcd_on(lcd_on), .lcd_blon(lcd_blon)
  );

  always #5  clock = ~clock;
  always #40 clk   = ~clk;

  // Tela remontada, como no tb_cpu.v
  reg [7:0] tela [0:31];
  integer   cursor = 0;
  integer   c;
  integer   telas  = 0;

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
        $display("]");
        telas = telas + 1;
      end
    end
  end

  // Um pedido: uma "instrucao LCD" de um ciclo do clk, depois espera a tela.
  task pede(input [3:0] f, input [13:0] n);
    integer antes;
    begin
      antes = telas;
      @(negedge clk); frase = f; num = n; we = 1'b1;
      @(negedge clk); we = 1'b0;
      wait (telas == antes + 1);
    end
  endtask

  initial begin
    pede(0, 0);      // Modo?
    pede(1, 0);      // Quantos progs?
    pede(2, 3);      // Qual programa? escolha n. 3
    pede(3, 7);      // Carregando do HD, programa 7
    pede(4, 7);      // Rodando, programa 7
    pede(5, 42);     // Timer: troca (numero de 2 digitos)
    pede(6, 905);    // Terminou (3 digitos)
    pede(7, 0);      // Fim da rodada
    pede(4, 1234);   // 4 digitos
    pede(4, 0);      // o zero aparece
    $display("telas=%0d", telas);
    $finish;
  end

endmodule
